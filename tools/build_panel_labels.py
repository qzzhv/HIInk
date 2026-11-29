"""Rasterize the phase labels and the six control icons at their native display sizes."""
import argparse
import hashlib
from itertools import groupby
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
FONT_DIR = ROOT / "fonts/roboto-condensed"
SOURCE_SHA256 = "dace262afcee68a5276f200d8026c57221735c0118ab5fda8c2c0d3dc409a8d0"
WEIGHT = 600

ICON_DIR = ROOT / "fonts/material-icons"
WORDS = ("WORK", "REST")
LETTERS = sorted(set("".join(WORDS)))
TRACKING = 1


def rectangles(mask):
    """Merge equal horizontal ink runs in consecutive rows into one draw call."""
    active = {}
    result = []
    for y in range(mask.height + 1):
        runs = set()
        if y < mask.height:
            pixels = (x for x in range(mask.width) if mask.getpixel((x, y)) >= 128)
            for _, group in groupby(enumerate(pixels), lambda pair: pair[1] - pair[0]):
                xs = [x for _, x in group]
                runs.add((xs[0], len(xs)))
        for x, width in sorted(active.keys() - runs):
            top = active.pop((x, width))
            result.append((x, top, width, y - top))
        for span in runs:
            active.setdefault(span, y)
    return result


def face(source, size):
    font = ImageFont.truetype(source, size)
    font.set_variation_by_axes([WEIGHT])
    top = min(font.getbbox(c, anchor="ls")[1] for c in LETTERS)
    bottom = max(font.getbbox(c, anchor="ls")[3] for c in LETTERS)
    advances = {c: round(font.getlength(c)) + TRACKING for c in LETTERS}
    widths = {word: sum(advances[c] for c in word) - TRACKING for word in WORDS}
    rows = [f"  {{height={bottom-top}, widths={{" +
            ", ".join(f"{word}={width}" for word, width in widths.items()) + "}, glyphs={"]
    for c in LETTERS:
        left, _, right, _ = font.getbbox(c, anchor="ls")
        left = min(0, left)
        mask = Image.new("L", (right - left, bottom - top))
        ImageDraw.Draw(mask).text((-left, -top), c, anchor="ls", font=font, fill=255)
        horizontal = rectangles(mask)
        vertical = [(y, x, h, w) for x, y, w, h in rectangles(mask.transpose(Image.Transpose.TRANSPOSE))]
        runs = min((horizontal, vertical), key=len)
        rows.append(f"    {c}={{advance={advances[c]}, rects={{")
        for i in range(0, len(runs), 5):
            rows.append("      " + ", ".join(f"{x+left},{y},{w},{h}" for x,y,w,h in runs[i:i+5]) + ",")
        rows.append("    }},")
    rows.append("  }},")
    return rows


def write_icons():
    # Codepoints from Google's MaterialIcons-Regular.codepoints. The size is the
    # em before trimming optical padding. Centre the ink within each tap target.
    symbols = {
        "add": (0xE145, 40), "remove": (0xE15B, 40),
        "play_arrow": (0xE037, 36), "pause": (0xE034, 48),
        "chevron_left": (0xE5CB, 36), "chevron_right": (0xE5CC, 36),
    }
    license_text = (ICON_DIR / "LICENSE.txt").read_text().strip()
    rows = ["-- Material Icons. Copyright 2018 Google, Inc. All Rights Reserved.",
            "-- Six glyphs rasterized for the reader by tools/build_panel_labels.py.",
            "--[[", license_text, "]]", "return {"]
    for name, (codepoint, size) in symbols.items():
        font = ImageFont.truetype(ICON_DIR / "MaterialIcons-Regular.ttf", size)
        mask = Image.new("L", (size, size))
        ImageDraw.Draw(mask).text((0, 0), chr(codepoint), font=font, anchor="lt", fill=255)
        mask = mask.point(lambda ink: 255 if ink >= 128 else 0)
        mask = mask.crop(mask.getbbox())
        runs = rectangles(mask)
        rows.append(f"  {name}={{width={mask.width}, height={mask.height}, rects={{")
        for i in range(0, len(runs), 5):
            rows.append("    " + ", ".join(f"{x},{y},{w},{h}" for x,y,w,h in runs[i:i+5]) + ",")
        rows.append("  }},")
    rows.append("}")
    (ROOT / "app/ui_icons.lua").write_text("\n".join(rows) + "\n")


def write_notices():
    # These licenses accompany the actual glyphs in the standalone installer.
    sections = [
        "Third-party notices for the reader application",
        "Roboto Condensed. Copyright 2011 The Roboto Project Authors. "
        "Source font metadata: Copyright 2011 Google Inc. All Rights Reserved. "
        "The WORK and REST labels are bitmap subsets. Google Fonts "
        "distributes this binary with OFL 1.1; the binary also names Apache 2.0. "
        "Both notices are reproduced here. https://github.com/google/fonts/tree/main/ofl/robotocondensed",
        (FONT_DIR / "OFL.txt").read_text().strip(),
        "Material Icons. Copyright 2018 Google, Inc. All Rights Reserved. "
        "Six glyphs have been rasterized for the reader. Apache License 2.0. "
        "https://github.com/google/material-design-icons",
        (ICON_DIR / "LICENSE.txt").read_text().strip(),
    ]
    destination = ROOT / "app/data/THIRD-PARTY-NOTICES.txt"
    destination.parent.mkdir(exist_ok=True)
    destination.write_text("\n\n".join(sections) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font", type=Path, required=True, help="pinned Roboto Condensed TTF (see README)")
    source = parser.parse_args().font
    if hashlib.sha256(source.read_bytes()).hexdigest() != SOURCE_SHA256:
        parser.error("unexpected Roboto Condensed font version (see README)")
    license_text = (FONT_DIR / "OFL.txt").read_text().strip()
    rows = ["-- Generated by tools/build_panel_labels.py from Roboto Condensed SemiBold.",
            "--[[", license_text, "]]", "return {", *face(source, 40), *face(source, 30), "}", ""]
    (ROOT / "app/panel_font.lua").write_text("\n".join(rows))
    write_icons()
    write_notices()
