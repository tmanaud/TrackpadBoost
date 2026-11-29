<h1><img src="docs/icon.png" width="48" height="48" alt="" align="top"> TrackpadBoost</h1>

Set each trackpad or mouse to as much as 8× its macOS pointer speed.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/demo-dark.webp">
  <img src="docs/demo-light.webp" alt="Three 4K displays. At the macOS maximum speed, crossing them takes 4 swipes of the trackpad; with TrackpadBoost ×4, one swipe.">
</picture>

## Why

<img align="right" width="440" src="docs/settings-light.png#gh-light-mode-only" alt="System Settings › Trackpad: the Tracking speed slider is already at its maximum.">
<img align="right" width="440" src="docs/settings-dark.png#gh-dark-mode-only" alt="System Settings › Trackpad: the Tracking speed slider is already at its maximum.">

Even at **Fast**, the highest trackpad speed in System Settings, crossing two
or three external 4K displays can take several swipes.

<br clear="right">

## Separate horizontal and vertical speeds

On trackpads, click the chain link to adjust each axis separately. Raise the
horizontal speed to cross side-by-side displays while keeping vertical
movements precise.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/axes-dark.png">
  <img src="docs/axes-light.png" alt="One speed of ×4 overshoots vertically; split speeds of ×4 horizontally and ×2 vertically land where you aim.">
</picture>

## What it does

- Adjust your MacBook trackpad, Magic Trackpad or mouse independently from
  the menu bar.
- Each device returns to its original macOS speed if TrackpadBoost quits or
  crashes.
- No network connection.

<img src="docs/menubar-panel.png" width="506" alt="TrackpadBoost in the macOS menu bar, next to the clock, its panel open: MacBook trackpad at ×2.3, Magic Trackpad not connected.">

## Install

<a href="../../releases/latest"><img src="docs/download.png" width="348" alt="Download for macOS: macOS 14+, Apple silicon, signed and notarized"></a>

1. Open the disk image and drag TrackpadBoost onto Applications, then open it.
2. Grant the required Accessibility permission from the menu bar panel.

## How it works

TrackpadBoost multiplies pointer speed after macOS applies its acceleration
curve.

## “Private API” sounds scary. It isn’t.

Apple keeps a secret garden: frameworks its own apps use every day (System
Settings, Universal Control, Sidecar) but that other developers may not touch,
or the Mac App Store says no. TrackpadBoost steps in, turns one knob per
device, and closes the gate behind it.

- **No driver, no admin password.** A regular app, Developer ID signed and
  notarized by Apple.
- **One number per device**: the speed multiplier macOS sets itself. Quitting
  puts yours back; a restart forgets it anyway.
- **Worst case after a macOS update:** the boost stops working and you get
  your normal speed.

Europe finds the garden less charming. The
[Digital Markets Act](https://digital-markets-act.ec.europa.eu/businesses-portal/interoperability/apple-specification-proceedings-interoperability-connected-devices-and-request-based-process_en)
requires gatekeepers to give developers the OS features their own apps use,
and in 2025 the Commission ordered Apple to open nine iPhone features. The Mac
isn’t covered yet. Until then, we climb the fence politely.

---

<details>
<summary><b>What it touches and what it can see</b></summary>

- **Speed**: writes the per-device `HIDPointerAccelerationMultiplier` of each
  trackpad and mouse through a monitor `IOHIDEventSystemClient`. The app
  registers no event callback on that client and never schedules it, so it
  observes no input through it. It reads each device's original value before
  changing it and puts that value back when switched off or quit (a value
  macOS had not set is put back as unset). macOS forgets the change when a
  device reconnects, so the app checks every 3 seconds and after wake.
- **Which trackpad is touched** (split speeds only): the `MultitouchSupport`
  framework tells the app whether fingers are on a given trackpad. The app
  uses only that yes/no and the time, not finger positions.
- **Separate horizontal and vertical speeds**: an event tap that receives
  pointer moves and drags only (never key presses) rescales their vertical
  part while fingers are on that trackpad. Limit: a palm resting on a trackpad
  while you move a mouse makes the mouse's vertical motion follow that
  trackpad's setting, and so does pointer motion posted by another app (remote
  control, Universal Control) while a finger is on that trackpad.
- **Mice**: one speed for both axes, ×1 for a mouse seen for the first time.
  Its card shows while it is connected.
- **One copy at a time**: a second copy of the app quits at once without
  touching any device.
- **Data**: settings are stored in the app's own preferences. Nothing is sent
  anywhere.

</details>

<details>
<summary><b>Uninstall</b></summary>

Quit TrackpadBoost from its panel (this restores the macOS speeds), turn off
"Open at login" first if you had turned it on, delete the app, and remove its
entry from System Settings › Privacy & Security › Accessibility.

</details>

<details>
<summary><b>If a device stays too fast or too slow</b></summary>

The app restores the speeds when it quits, at logout, and when it is ended
with `kill`. After a crash or a forced quit (`kill -9`), open TrackpadBoost
again: it notices the speed it left behind and restores it, even when that
device is switched off in the panel. Disconnecting and reconnecting the
device, or restarting the Mac, also brings back the macOS speed.

</details>

<details>
<summary><b>Build from source</b></summary>

Needs the Xcode 16 command line tools or later (Swift 5.10+).

```sh
./build.sh          # builds build/TrackpadBoost.app
./build.sh install  # also copies it to ~/Applications and opens it
./build.sh release  # Developer ID signature, notarization, stapling, DMG
```

To keep the Accessibility permission across rebuilds, sign with a stable
identity: put its name or SHA-1 in `IDENTITY` or in `.signing-identity` (not
tracked). Without one the app is signed ad hoc and macOS asks again after each
build. `release` needs `RELEASE_IDENTITY` and `NOTARY_PROFILE`, from the
environment or `.release.env` (not tracked); see the top of `build.sh`.

Building with `-D PREVIEW` turns off every write to devices and every event
tap. `tools/renderpanel.swift` uses it to render the panel off-screen. The DMG window is laid out by `tools/dmg-settings.py` (dmgbuild, installed by `build.sh` in `build/.venv`) over `tools/dmg-background.tiff`, rendered from `tools/dmg-background.html`.

The CI (`.github/workflows/build.yml`) builds every push and pull request,
without secrets. Releases are made locally with `./build.sh release`, then
`gh release create vX.Y build/TrackpadBoost-X.Y.dmg`, so the Developer ID key
never leaves the Mac.

</details>

MIT license, see [LICENSE](LICENSE).
