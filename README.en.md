<img align="right" src="docs/design/logo.png" width="80" height="80" alt="HIInk timer showing 00:30" />

# HIInk — HIIT & WOD Timer

[Русский](README.md) · **English**

Turn your **Xteink X4 Pro** into a gym clock. Start your saved workout with one press, or tap anywhere on the clock face to count a round in AMRAP. All six timers and 12 benchmark workouts run offline.

**[Download HIInk.xtapp](https://github.com/qzzhv/HIInk/releases/latest/download/HIInk.xtapp)** · [Installation](#installation) · [All releases](https://github.com/qzzhv/HIInk/releases)

For the **Xteink X4 Pro** running **XTOS Licorice** with **InkApp API 2.33** or later.

![A landscape Tabata session changes from a light work screen to a dark rest screen. A second cell fills when round two begins.](docs/design/tabata.gif)

The round number on the left has a checkerboard fill and a thin outline. The solid digits on the right count down to the next phase. The screen turns dark during rest.

HIInk defers full screen refreshes during work. On long intervals, the reader may still flash briefly to clear ghosting. If **WORK** is still highlighted after the flash, keep going.

## Installation

1. Copy the downloaded `HIInk.xtapp` file to your reader’s microSD card.
2. On the reader, open **All Files → All**, select the file, then choose **Install**.
3. Open **Ink App → HIInk**. The first launch uses English and landscape orientation. Open **Settings** to switch to Russian, rotate the screen or change the countdown before a workout.

Installing HIInk over CrossFit Clock keeps your settings. Keep the app open during your workout. [Portrait screenshots](docs/design/portrait-en.png)

## Start a workout

- **Repeat your last workout.** Tap **Start** or press the upper side button. HIInk remembers your choice.
- **Choose another timer.** Tap its name and then **Start**. Pick a preset or enter a value. In Tabata, **Adjust** lets you change work time, rest time and the number of rounds.
- **Edit a quick preset.** Select one of the three buttons to the left of **Custom**, tap **Adjust**, change the timer and tap **Save**. The button shows the new settings. In Tabata, **6×40/20** means six rounds of 40 seconds of work and 20 seconds of rest. **Back** discards edits. To use the changes for one workout, tap **Start** directly from the editor.
- **Count a round.** In AMRAP, tap the clock face or press the lower side button. Tap **Undo lap** to undo an extra round. The upper side button pauses and resumes the clock.
- **Set an exact interval.** Enter 23 seconds for EMOM and the timer and saved preset will use exactly 23 seconds. From that value, the **−** button selects 15 seconds and **+** selects 30.

![Editing the second Tabata preset and the home screen after saving. The second button now selects six rounds of 40 seconds of work and 20 seconds of rest.](docs/design/presets-en.png)

<details>
<summary>Watch a round being counted and undone in portrait mode</summary>

<img src="docs/design/amrap-en.gif" width="320" alt="An AMRAP session starts in portrait. The athlete logs two rounds, undoes the second and pauses the clock." />

</details>

## Six timers

| Timer | How it works |
| --- | --- |
| AMRAP | Complete as many rounds as possible before the countdown ends. Tap to log each one. |
| For Time | Track total elapsed time. Set a goal of 1–99 rounds and tap the clock face after each one. The final tap finishes the workout. With the goal set to 0, tap **Finish** yourself. A time cap is optional in either case. |
| EMOM | Start a new interval on a schedule. Choose the interval length and number of rounds. |
| Tabata | Alternate work and rest. The default is eight rounds of 20 seconds on and 10 seconds off. |
| Stations | Move between stations on the clock, rest between rounds and record each round’s score. |
| Each Round for Time | Time each round separately, take a timed rest and review the splits at the finish. |

**12 benchmark WODs (workouts of the day).** Choose from Cindy, Fran, Chelsea, Fight Gone Bad, Hope, Barbara, Helen, Grace, Isabel, Annie, Angie and Mary. Tap a name to see the movements or tap **Start** beside it to begin immediately. [Workout reference](https://www.crossfit.com/faq)

## Training in blocks

Chain timers and rest periods into a single workout. For example, a 6-minute EMOM, 90 seconds of rest and an 8-minute AMRAP take **15:30**. HIInk advances through the plan and saves one history entry with the results of each block. During rest, **Next** shows what comes next. Marking a lap shows its duration and how it compares with the preceding lap.

[Three-block workout on the reader (Russian)](docs/design/block-plan.png)

Choose **Work** or **Rest** and enter the duration in seconds. To advance by hand, leave **Manual** selected and save the block. When editing a timed block, tap **Manual** to switch it back. After the first digit that key becomes **0**, so you can enter values such as 30 seconds. Block preset buttons show the same parameters as the home screen. Tap **Next block** to advance, including during a timed interval, or **Finish plan** on the last block. History keeps the actual time spent in each block.

## History and results

Open **History** on the home screen and choose a workout to see the same summary you saw at the finish. In AMRAP, compare each round with your average and fastest round. In Stations, check each round’s points and the total. History stays on the reader. If the reader loses power, the interrupted workout keeps its last saved marks.

Tap **Record result** in the summary at the finish or in History. A benchmark workout opens its own scoring fields. For a free timer, choose what to record. For example, after eight full rounds of Cindy and seven push-ups in the ninth, HIInk counts the five preceding pull-ups and shows **8 rounds + 12 reps**. To make a correction, tap **Edit result**. Your original splits stay in the summary.

In History, tap **Repeat** beside a timer, WOD or plan, review the settings and tap **Start**. For an older entry without a settings snapshot, review the suggested parameters. The filters are **Last 7 days**, **Last 30 days** and **All**. Add the HIInk widget in the Xteink phone app’s Dynamic Desk editor and tap it to open the corresponding workouts. In HIInk Settings you can enable the lock screen to see counts by mode for the same period.

<img src="docs/design/portrait-finish-en.png" width="320" alt="Cindy finish screen in portrait showing 20:00, eight rounds plus twelve reps, and the measured splits." />

<details>
<summary>Development and builds</summary>

Run `uv run tools/capture_previews.py` from the repository root to refresh the screenshots and GIFs in both languages. It runs the app in inkemu. The emulator uses a substitute system font, so lettering can differ slightly on the reader.

The app, segment font, manifest and icon live in `app/`. To preview the app, choose **Folder…** in inkemu and select `app/`. Run `lua5.4 tests/session.lua` from the repository root to exercise the timers and controls. [Open inkemu](https://ermakov-oleg.github.io/inkemu/)

The clock uses a 13-segment grid for digits and the Pr, UP and En indicators. Run `python3 tools/build_clock_font.py` to generate the device outlines and `build/ClockSegment.bdf`. At full size the segments have a four-pixel gap. A separate outline keeps segments distinct in small previews.

Menus, buttons, timer names and exercises use the XTOS system font. The clock digits have their own segment geometry. The WORK and REST indicators use bitmap letters from Roboto Condensed SemiBold. Six Material Icons cover playback, counting and navigation.

To regenerate the phase indicators and icons, download the pinned TTF and run `python3 tools/build_panel_labels.py --font /path/to/RobotoCondensed.ttf` with Pillow installed. The script checks the source SHA-256 before rendering. Ordinary builds use the pre-rendered assets in `app/`. [Roboto Condensed source](https://github.com/google/fonts/blob/69d0549e8fc7ad72e1531734c81237be401ec4fd/ofl/robotocondensed/RobotoCondensed%5Bwght%5D.ttf) · [Material Icons](https://developers.google.com/fonts/docs/material_icons)

To build an installable package, use Python with `cryptography` and `Pillow` and the pinned XTApp packer.

```sh
git clone https://github.com/omer-faruq-xteink/touch-licorice-apps.git .packer
git -C .packer checkout e8309e49be1a98a5d664cd1247a0500e68237e7f
python3 tools/build_release.py --packer .packer/xtpack.py
```

### Releases

GitHub Actions tests and builds pull requests and changes to `main`. To publish, update the version in `app/manifest.json`, push the change to `main`, then push a matching version tag on that commit. Release notes go in `docs/releases/<version>.md`. The workflow attaches `HIInk.xtapp`, SHA-256 checksums and third-party notices. For a manual run, select the release tag in **Actions → Build and release → Run workflow**.

For the same local check, pass the current tag to the builder, for example `python3 tools/build_release.py --packer .packer/xtpack.py --tag v1.6.1`. Outputs go to `dist/`. [Release history](https://github.com/qzzhv/HIInk/releases) · [Product specification (Russian)](SPEC.md) · [Publication notes (Russian)](docs/publication.md)

</details>

[Report a bug or suggest an idea](https://github.com/qzzhv/HIInk/issues) · [Code license (MIT)](LICENSE) · [Font and icon notices](app/data/THIRD-PARTY-NOTICES.txt)
