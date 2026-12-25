#!/bin/bash
# Tries to bring this checkout's Lanes down, for about a minute, away from real ones (as review.sh does):
# eight conversations writing long replies while everything around them changes size, opens and closes
# (Sources/Lanes/Debug/DebugStress.swift). Says whether it's still there, and what it took.
#
#   scripts/demo/stress.sh [seconds] [seed] [only]    (review.sh build first; only: size,sidebar,panes,panel,text,…)
set -euo pipefail
cd "$(dirname "$0")/../.."
APP="$PWD/build/review/Lanes.app"; KEY="$(printf %s "$PWD" | shasum | cut -c1-8)"
DEMO="${TMPDIR:-/tmp}/lanes-stress-$KEY/$(date +%H%M%S)"; HOME_DIR="$DEMO/home"; mkdir -p "$DEMO"
[ -x "$APP/Contents/MacOS/Lanes" ] || { echo "Build it first: scripts/demo/review.sh build" >&2; exit 1; }
if pgrep -f "$APP/Contents/MacOS/Lanes" >/dev/null; then echo "It's open already: scripts/demo/review.sh stop" >&2; exit 1; fi
python3 scripts/demo/make-big-home.py "$HOME_DIR"
: > "$DEMO/act"
open -g -n --stderr "$DEMO/err.txt" --env LANES_TEST_HOME="$HOME_DIR" --env LANES_DEBUG_OFFSCREEN=1 \
  --env LANES_DEBUG_STATE_FILE="$DEMO/state.json" --env LANES_DEBUG_ACTION_FILE="$DEMO/act" "$APP"
sleep 5
PID="$(pgrep -f "$APP/Contents/MacOS/Lanes")"
alive() { kill -0 "$PID" 2>/dev/null; }
memory() { ps -o rss= -p "$PID" | awk '{printf "%d MB", $1 / 1024}'; }
echo "open, pid $PID, $(memory)"
for n in 1 2 3 4 5 6 7 8; do printf 'newSession account=Work folder=%s rc=0\n' "$HOME_DIR/projects/p$n"; done > "$DEMO/act"; sleep 3
{ for n in 1 2 3 4 5 6 7 8; do echo "chatSend session=p$n text=Write at length"; done
  echo "select session=p1"; for n in 2 3 4; do echo "select session=p$n beside=1"; done; } > "$DEMO/act"; sleep 2
echo "stress seconds=${1:-45} seed=${2:-1}${3:+ only=$3}" > "$DEMO/act"
for _ in $(seq $((${1:-45} + 4))); do sleep 1; alive || break; done
if alive; then
  echo "still there, $(memory); $(cat "$DEMO/stress.txt" 2>/dev/null || echo "it hasn't finished: it may hang")"
  kill "$PID"
else
  echo "IT ENDED. What it said last ($DEMO/err.txt):"; grep -v '^$' "$DEMO/err.txt" | tail -40; exit 1
fi
