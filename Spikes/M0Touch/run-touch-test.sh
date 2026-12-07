#!/bin/bash
# M0 step 1: build the touch spike and listen to the trackpad for 30 seconds.
# The log is written to Spikes/logs/touch-test.log so Claude can read it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LOGDIR="$HERE/../logs"
mkdir -p "$LOGDIR"
cd "$HERE"
[ -f Sources/m0-touch/BuildStamp.swift ] || printf 'let buildStamp = "dev"\n' > Sources/m0-touch/BuildStamp.swift
swift build -c release
BIN="$(swift build -c release --show-bin-path)"
if [ "${1:-}" = "pressure2" ]; then
  "$BIN/m0-touch" pressure2 --log "$LOGDIR/pressure2-test.log"
elif [ "${1:-}" = "pressure" ]; then
  "$BIN/m0-touch" pressure --log "$LOGDIR/pressure-test.log"
elif [ "${1:-}" = "shape" ]; then
  "$BIN/m0-touch" shape --log "$LOGDIR/shape-test.log"
elif [ "${1:-}" = "midi" ]; then
  "$BIN/m0-touch" midi "${2:-120}" --log "$LOGDIR/midi-test.log"
else
  "$BIN/m0-touch" "${1:-30}" --log "$LOGDIR/touch-test.log"
fi
