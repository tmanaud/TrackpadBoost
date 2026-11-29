#!/bin/zsh
# ./build.sh           builds build/TrackpadBoost.app
# ./build.sh install   also installs it in ~/Applications and opens it
# ./build.sh release   signs with Developer ID, notarizes, staples, and zips
#                      it as build/TrackpadBoost-<version>.zip for a GitHub release
#
# Local builds: sign with a stable identity so the Accessibility grant survives
# rebuilds: put its name or SHA-1 in IDENTITY or in .signing-identity (not
# tracked). Without one the app is signed ad hoc, and macOS asks again after
# each build.
# Release: needs RELEASE_IDENTITY (the SHA-1 or full name of a "Developer ID
# Application" identity) and NOTARY_PROFILE (a notarytool keychain profile, see
# `xcrun notarytool store-credentials`), from the environment or from
# .release.env (not tracked), e.g.:
#   RELEASE_IDENTITY=0123...ABCD
#   NOTARY_PROFILE=my-profile
set -euo pipefail
cd "${0:A:h}"
APP=build/TrackpadBoost.app
MODE="${1:-}"
if [[ "$MODE" == "release" ]]; then
  if [[ -f .release.env ]]; then source ./.release.env; fi
  : "${RELEASE_IDENTITY:?set RELEASE_IDENTITY (environment or .release.env)}"
  : "${NOTARY_PROFILE:?set NOTARY_PROFILE (environment or .release.env)}"
  # Ship only committed code.
  if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    echo "Uncommitted changes: commit them before a release" >&2; exit 1
  fi
  IDENTITY="$RELEASE_IDENTITY"
else
  if [[ -z "${IDENTITY:-}" && -f .signing-identity ]]; then IDENTITY=$(<.signing-identity); fi
  IDENTITY="${IDENTITY:--}"
fi
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS"
swiftc -O -parse-as-library -target arm64-apple-macos14 -F /System/Library/PrivateFrameworks -framework MultitouchSupport Sources/*.swift -o "$APP/Contents/MacOS/TrackpadBoost"
cp Info.plist "$APP/Contents/"
# App icon, drawn from the same mark as the menu bar glyph (Sources/Glyph.swift).
mkdir -p "$APP/Contents/Resources"
ICONTMP=$(mktemp -d)
trap 'rm -rf "$ICONTMP"' EXIT
cp tools/makeicon.swift "$ICONTMP/main.swift"
swiftc -O -target arm64-apple-macos14 "$ICONTMP/main.swift" Sources/Glyph.swift -o "$ICONTMP/makeicon"
"$ICONTMP/makeicon" "$APP/Contents/Resources/AppIcon.icns" "$ICONTMP/AppIcon.iconset"
if [[ "$MODE" == "release" ]]; then
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
  VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
  ZIP="build/TrackpadBoost-$VERSION.zip"
  rm -f "$ZIP"
  # Submit a temporary archive; the release name only appears once every check passed.
  ditto -c -k --keepParent "$APP" "$ICONTMP/submit.zip"
  xcrun notarytool submit "$ICONTMP/submit.zip" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$ICONTMP/notary.log"
  grep -q "status: Accepted" "$ICONTMP/notary.log" || { echo "Notarization not accepted" >&2; exit 1; }
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
  ditto -c -k --keepParent "$APP" "$ICONTMP/release.zip"  # with the ticket stapled
  mv "$ICONTMP/release.zip" "$ZIP"
  echo "Release ready: $ZIP"
else
  codesign --force --options runtime --sign "$IDENTITY" "$APP"
fi
if [[ "$MODE" == "install" ]]; then
  # SIGTERM: the app restores the trackpads before exiting. Wait for it.
  pkill -TERM -x TrackpadBoost || true
  for i in {1..100}; do pgrep -x TrackpadBoost >/dev/null || break; sleep 0.1; done
  if pgrep -x TrackpadBoost >/dev/null; then
    echo "TrackpadBoost is still running: quit it, then install again" >&2; exit 1
  fi
  rm -rf ~/Applications/TrackpadBoost.app && mkdir -p ~/Applications && cp -R "$APP" ~/Applications/
  open ~/Applications/TrackpadBoost.app
fi
