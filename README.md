# DAW Magic Input

**Turn your Apple Magic Trackpad into a MIDI controller for your DAW.** Free and open source.

[Česky](README.cs.md)

DAW Magic Input is a small macOS menu-bar app. Tap the trackpad with five fingers and it
becomes an instrument: note grids, piano-style keyboards, CC sliders and XY pads, in any
arrangement you like. A window shows a live map of the trackpad, so you always see where
your fingers are.

- **Free layout of the surface** — divide the trackpad into zones of different types and sizes
  (note grid, keyboard, slider, XY pad). Six built-in layouts plus your own, made in the
  built-in editor.
- **Velocity from how hard you tap** (Force Touch trackpads), with Sensitive / Normal / Firm
  curves or a fixed velocity.
- **Aftertouch** from pressing a held note harder — channel or polyphonic.
- **MPE** — slide sideways for per-note pitch bend, up and down for CC 74, press for pressure.
- **Calibration** — a one-minute guided run tunes velocity and aftertouch to your trackpad and
  your hand.
- While playing, the cursor, clicks and system gestures are blocked, so a touch is always a
  note and never a click in your DAW.
- English and Czech.

## Requirements

- A Mac with Apple Silicon and **macOS 27** or later.
- A **Magic Trackpad** (tested: Magic Trackpad with USB-C, 2024).
- Built-in MacBook trackpads should work but have **not been tested yet** — reports are very
  welcome (see [Help wanted](#help-wanted)). A MacBook without Force Touch (e.g. MacBook Neo)
  plays with a fixed velocity. Magic Mouse is planned.
- Any DAW or app that accepts MIDI input (developed with Tracktion Waveform).

## Install

1. Download `DAW-Magic-Input-<version>.dmg` from
   [Releases](https://github.com/TatulaMac/daw-magic-input/releases) and open it.
2. Drag **DAW Magic Input** onto **Applications**.
3. Open it from Applications. The app is free and not signed by Apple, so macOS refuses
   it the first time. Then:
   1. Open **System Settings → Privacy & Security**.
   2. Scroll down. Next to the message about *DAW Magic Input* click **Open Anyway**.
   3. Confirm. From now on it opens normally.
4. A welcome window explains the rest. The app has no Dock icon; it is in the **menu bar**
   (top right) as a hand icon. The window opens by itself only the first time; later you
   find it in the menu under **Getting Started…**. Its **Start Playing** button starts
   playing, just like the five-finger tap.
5. **Allow Accessibility:** in the welcome window click *Open Accessibility Settings…*, then
   turn on **DAW Magic Input** in **System Settings → Accessibility**. The app needs this to
   stop the trackpad from moving the cursor and clicking while you play. Without it, no MIDI
   is sent.

The app sends nothing over the internet and collects no data.

### Updating

Quit the app (menu → Quit), replace it in Applications with the new version and open it.
Because the app is not signed by Apple, macOS treats every new version as a new app: turn
**DAW Magic Input** on again in **System Settings → Accessibility** (if an old entry is there,
remove it with "–" first).

## Set up your DAW

1. Create an instrument track (any synth).
2. As its MIDI input choose **DAW Magic Input** (or "all MIDI inputs").
3. **Arm the track for recording** or turn on input monitoring — otherwise the track
   receives MIDI but you hear nothing.

## Play

- **Tap the trackpad with all five fingers at once** (a short, still tap). The playing window
  appears; lift your fingers and play.
- **Esc** stops playing and gives you the cursor back.
- **Control+1 … Control+0** switch between the first ten layouts while playing.
- All settings are in the menu-bar menu: layout, sensitivity, aftertouch, MPE, window size,
  transparency and position, calibration, language.

## Layouts

Built-in: Note Grid, Note Grid + XY Pad, Keyboard, Keyboard + Sliders, Two Keyboards, Sliders.

- **Layout → Edit Layout…** opens the editor: add zones with "+", drag to move, drag the
  handles to resize, set notes, scales, MIDI channels, CC numbers and ranges in the
  inspector. Changes are saved automatically; editing a built-in layout makes your own copy.
- **Layout → Manage Layouts…**: reorder (the order decides the Control+digit shortcuts),
  hide, duplicate, rename, delete.
- Layouts are JSON files in `~/Library/Application Support/DAW Magic Input/Layouts` — easy to
  back up and share.

## Sensitivity, aftertouch and MPE

- **Sensitivity**: how tap force turns into velocity — Sensitive, Normal, Firm, or Fixed (the
  velocity set in the layout).
- **Aftertouch**: Off, Channel (most synths) or Polyphonic. Press a held note harder.
- **MPE**: turn it on only for a synth with MPE enabled (e.g. Vital, Massive X). Each note gets
  its own MIDI channel; sliding sideways bends that note (±48 semitones range), sliding up and
  down sends CC 74, pressing sends pressure.

These menus appear only on trackpads that sense pressing force.

## Calibration

**Calibration → Calibrate…** guides you through four short steps in the playing window (soft
taps, a resting finger, a firm press, hard taps; Esc cancels). The app checks the result,
saves it and uses it at once. **Calibration → Default** switches back to the built-in values.
Calibration is optional — the Magic Trackpad is already measured.

## Help wanted

**Do you have a MacBook?** Please try the app on its built-in trackpad and tell us how it
plays. Even better: run a calibration, then choose **Calibration → Show Calibration File** and
attach the file to a [new issue](https://github.com/TatulaMac/daw-magic-input/issues). It holds
only the Mac model and the measured numbers (no personal data). Checked results become the
default for that MacBook model, so the next owner doesn't need to calibrate.

Bug reports and ideas are welcome as issues too.

## Build from source

Needs Xcode 27 (for the Swift toolchain and `actool`, which compiles the icon).

```bash
git clone https://github.com/TatulaMac/daw-magic-input.git
cd daw-magic-input
swift test               # unit tests
./build.sh               # dist/DAW Magic Input.app
./build.sh install       # copy to ~/Applications and start it
./release.sh             # dist/DAW-Magic-Input-<version>.dmg (always ad-hoc signed)
```

Device profiles (trackpad size, edge reserve, force range) are JSON files in
`Sources/TouchInput/Profiles`. A file with the same `id` in
`~/Library/Application Support/DAW Magic Input/Devices` replaces a shipped one — handy for
trying values for another device.

### How it works

Touches are read from macOS's private `MultitouchSupport` framework;
it is isolated in the `TouchInput` module. A
private API can change with a macOS update — if the app stops seeing touches after an update,
please open an issue. Notes go out through a CoreMIDI virtual source. While playing, a
Quartz event tap blocks the cursor, clicks and gestures (this is what needs Accessibility).

## License

[MIT](LICENSE) © 2026 TatulaMac. Developed with [Claude Code](https://claude.com/claude-code).

Not affiliated with Apple. Magic Trackpad, Magic Mouse and MacBook are trademarks of Apple Inc.
