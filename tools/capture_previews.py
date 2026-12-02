# /// script
# requires-python = ">=3.11"
# dependencies = ["inkemu==0.2.0", "Pillow==13.0.0"]
# ///
"""Capture the README illustrations by operating HIInk in the offline emulator."""
from pathlib import Path
from tempfile import TemporaryDirectory

from inkemu import Emu
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
DESIGN = ROOT / "docs/design"


def shot(emu):
    if emu.errors:
        raise RuntimeError(emu.errors)
    return emu.shot().convert("L")


def animation(name, frames, delays):
    frames[0].save(DESIGN / name, save_all=True, append_images=frames[1:],
                   duration=delays, loop=0, optimize=True, disposal=1)


def grid(name, rows):
    width, height = rows[0][0].size
    gutter = 8
    result = Image.new("L", (len(rows[0]) * (width + gutter) - gutter,
                             len(rows) * (height + gutter) - gutter), 225)
    for y, row in enumerate(rows):
        for x, frame in enumerate(row):
            assert frame.size == (width, height)
            result.paste(frame, (x * (width + gutter), y * (height + gutter)))
    result.save(DESIGN / name)


def capture(state_dir, language):
    ru = language == "ru"

    def word(english, russian):
        return russian if ru else english

    def launch(scene):
        emu = Emu(ROOT / "app", state_dir=state_dir / language / scene,
                  firmware_api=(2, 33), start_time="2026-01-01T09:00:00", net="replay")
        if ru:
            emu.tap_text("Settings")
            emu.tap_text("Русский")
            emu.tap_text("Назад")
        return emu

    settings = word("Settings", "Настройки")
    back = word("Back", "Назад")
    start = word("Start", "Старт")
    tabata = word("Tabata", "Табата")
    adjust = word("Adjust", "Изменить")

    emu = launch("tabata")
    home = shot(emu)
    emu.tap_text(settings)
    settings_screen = shot(emu)
    emu.tap_text(back)
    emu.tap_text(tabata)
    emu.tap_text(start)
    emu.advance(23_000)  # 10 s preparation, then 13 of the 20 work seconds.
    work = shot(emu)
    frames = []
    for delta in (5_000, 1_000, 1_000, 1_000):
        emu.advance(delta)
        frames.append(shot(emu))
    emu.advance(2_000)
    rest = shot(emu)  # Same 00:07 as the work frame for the comparison.
    for delta in (6_000, 1_000):
        emu.advance(delta)
        frames.append(shot(emu))
    assert [f.getpixel((0, 0)) for f in frames] == [255, 255, 0, 0, 0, 255]
    animation(word("tabata.gif", "tabata-ru.gif"), frames, [1800, 1000, 1600, 1100, 1100, 2100])
    if ru:
        home.save(DESIGN / "quick-start.png")
        grid("display-and-menus.png", [[work, rest], [home, settings_screen]])
        clock = launch("amrap-landscape")
        clock.tap_text(start)
        clock.advance(10_000)
        for seconds in (43, 80, 75):
            clock.advance(seconds * 1000)
            clock.tap(390, 170)
        shot(clock).save(DESIGN / "workout.png")

        plan = launch("block-plan")
        plan.tap_text("Блоки")
        for mode, old, new in (("EMOM", "10", "6"), ("Отдых", None, "90"),
                               ("AMRAP", "10 мин", "8")):
            plan.tap_text("+ Блок")
            plan.tap_text(mode)
            if old:
                plan.tap_text(old)
            for digit in new:
                plan.tap_text(digit)
            if old:
                plan.tap_text("Готово")
            plan.tap_text("Сохранить блок")
        expected = ("Всего 15:30", "1 · EMOM", "06:00", "2 · Отдых", "01:30", "3 · AMRAP", "08:00")
        assert all(plan.has_text(text) for text in expected)
        shot(plan).save(DESIGN / "block-plan.png")

        manual = launch("manual-blocks")
        manual.tap_text("Блоки")
        for mode in ("Работа", "Отдых"):
            manual.tap_text("+ Блок")
            manual.tap_text(mode)
            if mode=="Отдых":
                interval_editor=shot(manual)
            manual.tap_text("Сохранить блок")
        manual.tap_text(start)
        manual.advance(57_000)
        manual.tap_text("Следующий блок")
        manual.advance(23_000)
        assert manual.has_text("Завершить план") and manual.has_text("2/2 · Отдых")
        shot(manual).save(DESIGN / "manual-rest.png")
        manual.tap_text("Завершить план")
        assert manual.has_text("Блоков завершено: 2/2")

        ordinary = launch("history-repeat")
        ordinary.tap_text("На время")
        ordinary.tap_text(start)
        ordinary.advance(57_000)
        ordinary.tap_text("Финиш")
        ordinary.tap_text("Настройки")
        ordinary.tap_text(back)
        ordinary.tap_text("История")
        assert ordinary.has_text("За 7 дней") and ordinary.has_text("Повторить")
        grid("interval-and-history.png", [[interval_editor, shot(ordinary)]])
        ordinary.tap_text("Повторить")
        assert ordinary.has_text("Лимит времени") and ordinary.has_text("Старт")

    emu = launch("portrait")
    emu.tap_text(settings)
    emu.tap_text(word("Portrait", "Портретная"))
    portrait_settings = shot(emu)
    emu.tap_text(back)
    frames = [shot(emu)]
    emu.tap_text(start)
    emu.advance(22_000)
    frames.append(shot(emu))
    for _ in range(2):
        emu.tap(240, 300)
        frames.append(shot(emu))
    undo = word("Undo lap", "Отменить круг")
    emu.tap_text(undo if emu.has_text(undo) else word("Undo", "Отменить"))
    frames.append(shot(emu))
    emu.tap_text(word("PAUSE", "ПАУЗА"))
    frames.append(shot(emu))
    counter = (0, 175, 145, 310)
    counts = [f.crop(counter).tobytes() for f in frames[1:5]]
    assert len(set(counts[:3])) == 3 and counts[1] == counts[3]
    animation(word("amrap-en.gif", "amrap.gif"), frames, [2300, 1500, 1400, 1400, 1400, 1800])

    emu.restart()
    emu.tap_text(tabata)
    emu.tap_text(adjust)
    if not ru:
        shot(emu).save(DESIGN / "tabata-adjust.png")
    emu.tap_text(start)
    emu.advance(33_000)
    grid(word("portrait-en.png", "portrait.png"), [[portrait_settings, shot(emu)]])

    emu = launch("presets")
    emu.tap_text(tabata)
    emu.tap_text(adjust)
    for old, new in [(word("20 s", "20 с"), "40"), (word("10 s", "10 с"), "20"), ("8", "6")]:
        emu.tap_text(old)
        for digit in new:
            emu.tap_text(digit)
        emu.tap_text(word("Done", "Готово"))
    editor = shot(emu)
    emu.tap_text(word("Save", "Сохранить"))
    assert emu.has_text(word("6 × 40 / 20 s", "6 × 40 / 20 с")) and emu.has_text("6×40/20")
    grid(f"presets-{language}.png", [[editor], [shot(emu)]])

    emu = launch("finish")
    emu.tap_text(settings)
    emu.tap_text(word("Portrait", "Портретная"))
    emu.tap_text(back)
    emu.tap_text("WOD")
    emu.tap_text("Cindy")
    emu.tap_text(start)
    emu.advance(10_000)
    for seconds in (132, 138, 130, 136, 135, 137, 133, 139):
        emu.advance(seconds * 1000)
        emu.key("down")
    emu.advance(120_000)
    emu.tap_text(word("Record result", "Записать результат"))
    emu.tap_text(word("Movement", "Упражнение"))
    emu.tap_text(word("Push-ups", "Отжимания"))
    emu.tap_text(word("Reps out of", "Повторы из"))
    emu.tap_text("7")
    emu.tap_text(word("Done", "Готово"))
    emu.tap_text(word("Save", "Сохранить"))
    assert emu.has_text(word("8 rounds + 12 reps", "8 кругов + 12 повторов"))
    shot(emu).save(DESIGN / word("portrait-finish-en.png", "portrait-finish.png"))


if __name__ == "__main__":
    with TemporaryDirectory() as temp:
        for locale in ("ru", "en"):
            capture(Path(temp), locale)
