#!/bin/bash
# M0 step 4/5: build the spike as a tiny app (so macOS asks for permissions for
# the app itself, not for Terminal), install it to ~/Applications and run it.
#   run-block-test.sh            -> block mode, 60 s (Esc stops earlier)
#   run-block-test.sh list       -> just list devices (packaging check)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LOGDIR="$(cd "$HERE/.." && pwd)/logs"
APP="$HOME/Applications/DMIM0.app"
mkdir -p "$LOGDIR" "$HOME/Applications"
cd "$HERE"
# A new build stamp on every run makes every run a real rebuild (new binary, new
# signature), so each run also tests that the Accessibility grant survives rebuilds.
printf 'let buildStamp = "%s"\n' "$(date +%Y%m%d-%H%M%S)" > Sources/m0-touch/BuildStamp.swift
swift build -c release
BIN="$(swift build -c release --show-bin-path)"

# Only rebuild the bundle when the binary changed, so the ad-hoc signature (and
# with it the granted permissions) stays the same between test runs.
if ! cmp -s "$BIN/m0-touch" "$APP/Contents/MacOS/m0-touch" 2>/dev/null; then
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS"
  cp "$BIN/m0-touch" "$APP/Contents/MacOS/m0-touch"
  cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.tatulamac.daw-magic-input.m0spike</string>
  <key>CFBundleName</key><string>DMIM0</string>
  <key>CFBundleExecutable</key><string>m0-touch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
  # Dev signing: a stable identity keeps the Accessibility grant across rebuilds.
  # Order: $DMI_SIGN_IDENTITY, then the first valid "Apple Development" identity
  # in the keychain (picked by hash, so no personal data lives in this script),
  # then ad-hoc ("-", grant is lost on every rebuild). Never used for releases.
  IDENTITY="${DMI_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development: /{print $2; exit}')}"
  IDENTITY="${IDENTITY:--}"
  codesign --force --sign "$IDENTITY" "$APP"
  echo "Signed with: $([ "$IDENTITY" = "-" ] && echo "ad-hoc" || echo "Apple Development identity")"
  echo "Installed new build: $APP"
fi

MODE="${1:-block}"
LOG="$LOGDIR/block-test-$(date +%Y%m%d-%H%M%S).log"   # never overwrite an earlier run
echo "Running DMIM0 ($MODE)… log: $LOG"
open -W -n "$APP" --args $MODE ${2:-60} --log "$LOG"
echo "----- end of log -----"
tail -n 25 "$LOG"
