#!/bin/bash
# Tries this checkout's Lanes with made-up accounts and conversations, away from real ones: its own
# app id, its own home folder, a stand-in `claude` that never goes online, and windows off screen.
#
#   scripts/demo/review.sh build                 a debug build in build/review
#   scripts/demo/review.sh start [seconds]       (makes the demo home first, if there's none)
#   scripts/demo/review.sh act "line" ["line"…]  debug actions (AGENTS.md), e.g. "select session=s1"
#   scripts/demo/review.sh shot NAME [width]     a picture of the window: $DEMO/shots/NAME.png
#   scripts/demo/review.sh state | stop | fresh [--many]  (fresh: a new demo home, beside the old one; --many: ~110 conversations)
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"; KEY="$(printf %s "$ROOT" | shasum | cut -c1-8)"
DEMO="${DEMO:-${TMPDIR:-/tmp}/lanes-demo-$KEY}"; mkdir -p "$DEMO/shots" "$DEMO/snap"
PAT="$ROOT/build/review/Lanes.app/Contents/MacOS/Lanes"
home() { [ -f "$DEMO/home.txt" ] && cat "$DEMO/home.txt" || true; }
fresh() { local h="$DEMO/home-$(date +%H%M%S)"; python3 scripts/demo/make-home.py "$h" "$@"; printf %s "$h" > "$DEMO/home.txt"; }
case "${1:-}" in
build) BUNDLE_ID="com.example.lanes-review-$KEY" CONFIG=debug ARCHS="$(uname -m)" OUT_DIR=build/review nice -n 10 scripts/build-app.sh 2>&1 | grep -E "error:|Built" || true ;;
fresh) shift; fresh "$@" ;;
start)
  [ -n "$(home)" ] || fresh
  : > "$DEMO/act"
  open -g -n --env LANES_TEST_HOME="$(home)" --env LANES_DEBUG_OFFSCREEN=1 --env LANES_DEBUG_STATE_FILE="$DEMO/state.json" \
    --env LANES_DEBUG_ACTION_FILE="$DEMO/act" --env LANES_DEBUG_SNAPSHOT_DIR="$DEMO/snap" "$ROOT/build/review/Lanes.app"
  sleep "${2:-4}"; pgrep -f "$PAT" > "$DEMO/pid"; echo "open, pid $(cat "$DEMO/pid")" ;;
act) shift; printf '%s\n' "$@" > "$DEMO/act"; sleep 1.7 ;;
shot)
  sleep 1.6; w="$(ls -S "$DEMO"/snap/window-*.png | head -1)"
  sips -f vertical "$w" --resampleWidth "${3:-1400}" --out "$DEMO/shots/$2.png" >/dev/null; echo "$DEMO/shots/$2.png" ;;
state) cat "$DEMO/state.json" ;;
stop)
  # Only the copy built from this folder, by its own path.
  for p in $(pgrep -f "$PAT" || true); do kill "$p"; done; sleep 0.5; echo "closed" ;;
*) sed -n '2,12p' "$0" ;;
esac
