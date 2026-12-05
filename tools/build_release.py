"""Build and verify the installable XTApp from this checkout."""
import argparse
import copy
import hashlib
import json
import runpy
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def stage_app(app, packer, manifest):
    shutil.copytree(ROOT / "app", app)
    shutil.copyfile(ROOT / "LICENSE", app / "data/LICENSE.txt")
    # Studio MCP syncs JSON in data/. The pinned device packer needs layout names at the root.
    manifest = copy.deepcopy(manifest)
    moved = set()
    for widget in manifest.get("widgets", []):
        for size, name in widget["layouts"].items():
            path = Path(name)
            if path.parent == Path("data"):
                if path not in moved:
                    target = app / path.name
                    if target.exists():
                        raise ValueError(f"widget layout conflicts with {path.name} in package root")
                    (app / path).rename(target)
                    moved.add(path)
                widget["layouts"][size] = path.name
    # xtpack normalizes text and generates banks.tsv. Declare what actually ships.
    upstream = runpy.run_path(str(packer))
    data_files = upstream["collect_data_files"](app)
    manifest = {**manifest, "data_files": [
        {"name": name, "format": Path(name).suffix[1:], "max_bytes": len(blob)}
        for name, blob in data_files
    ]}
    (app / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False))
    icons = upstream["collect_icons"](app)
    return manifest, icons


def verify_package(package, packer, app, manifest, icons):
    inspector = packer.parent / "tools/vendor/xtapp.py"
    info = json.loads(subprocess.check_output([sys.executable, inspector, "info", package, "--json"]))
    if info["format"] != "licorice":
        raise ValueError("expected an XTOS Licorice package")
    for name, value in manifest.items():
        if info["manifest"].get(name) != value:
            raise ValueError(f"unexpected {name} in packaged manifest")

    size = package.stat().st_size
    header = info["header"]
    if header["total_size"] != size:
        raise ValueError("incomplete package")
    # Xteink API contract, Appendix A: hosts through 2.32 accept up to 32 MiB.
    api_version = tuple(map(int, manifest["api"].split(".")))
    limit = (128 if api_version >= (2, 33) else 32) * 1024 * 1024
    if size > limit:
        raise ValueError(f"package is {size} bytes, above the {limit}-byte limit for API {manifest['api']}")

    sections = info["sections"]
    for name in ("code", "data", "icons"):
        if not sections[name][1]:
            raise ValueError(f"package is missing the {name} section")
    spans = [(span, name) for name, span in sections.items()
             if name != "feature_mask" and span != [0, 0]]
    contents = memoryview(package.read_bytes())
    end = header["manifest_offset"] + header["manifest_length"]
    for (offset, length), name in sorted(spans):
        if offset < end or length == 0 or offset + length > size:
            raise ValueError(f"invalid {name} section at {offset} with length {length}")
        end = offset + length
        if not any(contents[offset:end]):
            raise ValueError(f"empty {name} section at {offset}")
    if end != size:
        raise ValueError("unaccounted bytes after the last section")

    # XTCO v1 stores a 16-byte header, a 104-byte entry per script, then its bytes.
    scripts = [p for p in app.rglob("*.lua")
               if not any(part.startswith(".") for part in p.relative_to(app).parts[:-1])]
    expected = 16 + sum(104 + script.stat().st_size for script in scripts)
    actual = sections["code"][1]
    if actual != expected:
        raise ValueError(f"code section is {actual} bytes, expected {expected} for {len(scripts)} scripts")
    # XTDT v1 uses a 16-byte header and an 80-byte entry per data file.
    layout_names = {name for widget in manifest.get("widgets", [])
                    for name in widget["layouts"].values()}
    expected_data = (16 + sum(80 + entry["max_bytes"] for entry in manifest["data_files"])
                     + sum(80 + (app / name).stat().st_size for name in layout_names))
    if sections["data"][1] != expected_data:
        raise ValueError("data section length differs from the declared file sizes")
    offset, length = sections["icons"]
    if contents[offset:offset + length] != icons:
        raise ValueError("packaged icon differs from icon.png")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--packer", type=Path, required=True, help="path to upstream xtpack.py")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    parser.add_argument("--tag", help="release tag, e.g. v1.4.0")
    args = parser.parse_args()
    manifest = json.loads((ROOT / "app/manifest.json").read_text())
    expected_tag = "v" + manifest["version"]
    if args.tag is not None and args.tag != expected_tag:
        parser.error(f"manifest expects {expected_tag}, received {args.tag}")
    args.output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=args.output) as temp:
        app = Path(temp) / "app"
        package = Path(temp) / "HIInk.xtapp"
        manifest, icons = stage_app(app, args.packer, manifest)
        subprocess.run([sys.executable, args.packer, app, "-o", package], check=True)
        verify_package(package, args.packer, app, manifest, icons)
        package = package.replace(args.output / package.name)
    notices = args.output / "THIRD-PARTY-NOTICES.txt"
    shutil.copyfile(ROOT / "app/data" / notices.name, notices)
    checksums = [f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}"
                 for path in (package, notices)]
    (args.output / "SHA256SUMS").write_text("\n".join(checksums) + "\n")
    print(f"Verified {package} ({package.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
