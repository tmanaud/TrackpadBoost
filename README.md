# TrackpadBoost

A macOS menu bar app that makes trackpads faster than the System Settings
maximum, with one setting per trackpad (built-in, Magic Trackpad), and
optionally different horizontal and vertical speeds. Connected mice get their
own speed setting too.

- Speed from ×0.5 to ×8 of your macOS speed, on a logarithmic slider (more
  precision at low values). A trackpad seen for the first time starts at ×1.5.
- The chain link between the rows splits the horizontal and vertical speeds.
- A disconnected trackpad keeps its settings.
- A mouse gets a card while it is connected, with one speed for both axes. A
  mouse seen for the first time starts at ×1 (its macOS speed); it keeps its
  settings when unplugged, and its card comes back when it is plugged in again.
- Quitting gives every trackpad back the exact speed it had before.

Requires macOS 14 or later on Apple silicon.

## Install

1. Download `TrackpadBoost-<version>.zip` from the
   [Releases](../../releases) page (signed and notarized), unzip it, and move
   `TrackpadBoost.app` to `/Applications` before opening it (the login item
   breaks if the app runs from Downloads).
2. Open it: its icon appears in the menu bar.
3. Click **Allow Accessibility** in its panel and turn TrackpadBoost on in
   System Settings › Privacy & Security › Accessibility. Every setting stays
   greyed out, and no speed is changed, until this permission is given.

## Uninstall

Quit TrackpadBoost from its panel (this restores the macOS speeds), turn off
"Open at login" first if you had turned it on, delete the app, and remove its
entry from System Settings › Privacy & Security › Accessibility.

## If a trackpad stays too fast or too slow

The app restores the speeds when it quits, at logout, and when it is ended
with `kill`. After a crash or a forced quit (`kill -9`), open TrackpadBoost
again: it notices the speed it left behind and restores it, even when that
trackpad is switched off in the panel. Disconnecting and reconnecting the
trackpad, or restarting the Mac, also brings back the macOS speed.

## How it works, and what it can see

- **Speed**: writes the per-device `HIDPointerAccelerationMultiplier` of each
  trackpad and mouse through a monitor `IOHIDEventSystemClient` (private API). The app
  registers no event callback on that client and never schedules it, so it
  observes no input through it. It reads each device's original value before
  changing it and puts that value back when switched off or quit. macOS forgets
  the change when a device reconnects, so the app checks every 3 seconds and
  after wake.
- **Which trackpad is touched** (split speeds only): the private
  `MultitouchSupport` framework tells the app whether fingers are on a given
  trackpad. The app uses only that yes/no and the time, not finger positions.
- **Separate horizontal and vertical speeds**: an event tap that receives
  pointer moves and drags only (never key presses) rescales their vertical part
  while fingers are on that trackpad. Limit: a palm resting on a trackpad while
  you move a mouse makes the mouse's vertical motion follow that trackpad's
  setting, and so does pointer motion posted by another app (remote control,
  Universal Control) while a finger is on that trackpad. The tap runs on its
  own thread, so a busy app never holds up the cursor.
- **One copy at a time**: a second copy of the app quits at once without
  touching any device.
- **Permission**: the panel requires the Accessibility permission before any
  setting can be used.
- **Data**: settings are stored in the app's own preferences. The app makes no
  network connection and sends nothing anywhere.

Because it uses private frameworks, it cannot ship on the Mac App Store and may
break with a macOS update.

## Build from source

Needs the Xcode 16 command line tools or later (Swift 5.10+).

```sh
./build.sh          # builds build/TrackpadBoost.app
./build.sh install  # also copies it to ~/Applications and opens it
./build.sh release  # Developer ID signature, notarization, stapling, zip
```

To keep the Accessibility permission across rebuilds, sign with a stable
identity: put its name or SHA-1 in `IDENTITY` or in `.signing-identity` (not
tracked). Without one the app is signed ad hoc and macOS asks again after each
build. `release` needs `RELEASE_IDENTITY` and `NOTARY_PROFILE`, from the
environment or `.release.env` (not tracked); see the top of `build.sh`.

Building with `-D PREVIEW` turns off every write to the trackpads, for
off-screen renders of the panel.

## Continuous integration

- `.github/workflows/build.yml` builds every push and pull request (ad hoc
  signature, no secrets).
- `.github/workflows/release.yml` runs on a `vX.Y` tag matching
  `CFBundleShortVersionString`: it imports the Developer ID identity into a
  temporary keychain, notarizes with an App Store Connect API key, and
  publishes `TrackpadBoost-X.Y.zip` as a GitHub release. It needs the
  repository secrets listed at the top of that file, in an environment named
  `release`.

## License

MIT, see [LICENSE](LICENSE).
