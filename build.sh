#!/bin/bash
# Builds "DAW Magic Input.app" from the Swift package.
#
#   ./build.sh            build "dist/DAW Magic Input.app"
#   ./build.sh install    build, copy to ~/Applications, (re)start it
#
# Signing: $DMI_SIGN_IDENTITY, else the first valid "Apple Development"
# identity in the keychain (keeps the Accessibility grant across rebuilds), else
# ad-hoc. This is for development builds only; release.sh will always sign ad-hoc.
set -euo pipefail

APP_NAME="DAW Magic Input"               # shown name (Finder, menu, MIDI input)
EXEC_NAME="DAWMagicInput"                # executable = SwiftPM product (no spaces)
BUNDLE_ID="io.github.tatulamac.daw-magic-input"   # final (owner, 2026-12-07; GitHub user TatulaMac)
VERSION="0.1.0"

ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

cd "$ROOT"
swift build -c release
BIN="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/$EXEC_NAME" "$APP/Contents/MacOS/$EXEC_NAME"
# Release builds (DMI_STRIP=1, set by release.sh): drop debug symbols — they hold the
# build machine's source paths.
if [ "${DMI_STRIP:-0}" = "1" ]; then
  strip -S -x "$APP/Contents/MacOS/$EXEC_NAME"
fi
# SwiftPM resource bundles (localized strings, device profiles);
# Bundle.module looks in Contents/Resources.
for bundle in "$BIN"/*.bundle; do
    cp -R "$bundle" "$APP/Contents/Resources/"
    # SwiftPM names these bundles after the package folder (on the maintainer's disk still
    # the working name); give them identifiers under the app's own. Found by path, not id.
    name="$(basename "$bundle" .bundle)"
    plutil -replace CFBundleIdentifier -string "$BUNDLE_ID.${name#*_}.resources" \
        "$APP/Contents/Resources/$name.bundle/Contents/Info.plist"
done

# App icon: made by the owner in Icon Composer (Resources/AppIcon.icon); actool turns it
# into Assets.car (the Liquid Glass icon) + AppIcon.icns (fallback). Needs Xcode.
ICON_TMP="$(mktemp -d)"
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP/Contents/Resources" \
    --app-icon AppIcon --platform macosx --minimum-deployment-target 27.0 --target-device mac \
    --output-partial-info-plist "$ICON_TMP/partial.plist" --output-format human-readable-text >/dev/null
rm -rf "$ICON_TMP"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$EXEC_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>cs</string></array>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 TatulaMac · MIT License</string>
</dict></plist>
PLIST

IDENTITY="${DMI_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development: /{print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
codesign --force --sign "$IDENTITY" "$APP"
echo "Built $APP (signed: $([ "$IDENTITY" = "-" ] && echo "ad-hoc" || echo "Apple Development identity"))"

if [ "${1:-}" = "install" ]; then
  DEST="$HOME/Applications/$APP_NAME.app"
  # Quit a running copy so the new build replaces it.
  if pgrep -x "$EXEC_NAME" >/dev/null; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    sleep 1
    pkill -x "$EXEC_NAME" 2>/dev/null || true
  fi
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "Installed and started: $DEST"
fi
