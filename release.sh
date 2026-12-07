#!/bin/bash
# Builds the release disk image: dist/DAW-Magic-Input-<version>.dmg
#
#   ./release.sh
#
# The app inside is ALWAYS signed ad-hoc: a developer certificate would put the
# maintainer's personal data (name / e-mail) into every download. Ad-hoc means users
# open it once via System Settings → Privacy & Security → "Open Anyway" (see README),
# and grant Accessibility again after each update.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="DAW Magic Input"
VERSION="$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$ROOT/build.sh")"
DMG="$ROOT/dist/DAW-Magic-Input-$VERSION.dmg"
APP="$ROOT/dist/$APP_NAME.app"

DMI_SIGN_IDENTITY=- DMI_STRIP=1 "$ROOT/build.sh"

# Check: ad-hoc, nothing personal in the signature.
SIGNATURE="$(codesign -dv "$APP" 2>&1)"
if [[ "$SIGNATURE" != *"Signature=adhoc"* ]] || [[ "$SIGNATURE" == *"Authority="* ]]; then
    echo "ERROR: the app is not ad-hoc signed — not releasing." >&2
    exit 1
fi
codesign --verify --strict "$APP"
# Check: no paths of the build machine left in the binary.
if LC_ALL=C grep -a -q -F "$ROOT" "$APP/Contents/MacOS/"*; then
    echo "ERROR: the binary still contains build paths — not releasing." >&2
    exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
xattr -cr "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"      # drag the app onto this

rm -f "$DMG"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs APFS -format UDZO "$DMG" >/dev/null
# Don't leave the ad-hoc app next to the developer build: it has the same bundle id,
# and if macOS records the Accessibility grant against the ad-hoc copy, the developer
# build (other signature) is no longer trusted — the toggle looks on, nothing works.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$APP" 2>/dev/null || true
rm -rf "$APP"

echo "Release image: $DMG"
shasum -a 256 "$DMG"
