#!/bin/bash
# Tries to bring this checkout's Lanes down, for about a minute, away from real ones (as review.sh does):
# eight conversations writing long replies while everything around them changes size, opens and closes, and agents
# start, change hands, help beside, work at one task, stop and fall over (Sources/Lanes/Debug/DebugStress.swift,
# StressAgents.swift). Says whether it's still there, what it took, and whether every word said to an agent is.
#
#   scripts/demo/stress.sh [seconds] [seed] [only]    (review.sh build first; only: size,sidebar,panes,panel,text,… or agents)
#   scripts/demo/stress.sh quit [rounds] [seed]       (quits, and falls over, in the middle of it, again and again in one
#                                                     home: is every word there when it opens again, and no program left?)
set -euo pipefail
cd "$(dirname "$0")/../.."
APP="${APP:-$PWD/build/review/Lanes.app}"; KEY="$(printf %s "$PWD" | shasum | cut -c1-8)"
DEMO="${TMPDIR:-/tmp}/lanes-stress-$KEY/$(date +%H%M%S)"; HOME_DIR="$DEMO/home"; mkdir -p "$DEMO"
[ -x "$APP/Contents/MacOS/Lanes" ] || { echo "Build it first: scripts/demo/review.sh build" >&2; exit 1; }
if pgrep -f "$APP/Contents/MacOS/Lanes" >/dev/null; then echo "It's open already: scripts/demo/review.sh stop" >&2; exit 1; fi
python3 scripts/demo/make-big-home.py "$HOME_DIR"
alive() { kill -0 "$PID" 2>/dev/null; }
memory() { ps -o rss= -p "$PID" | awk '{printf "%d MB", $1 / 1024}'; }
act() { printf '%s\n' "$@" > "$DEMO/act"; }
open_it() {
  : > "$DEMO/act"
  open -g -n --stderr "$DEMO/err.txt" --env LANES_TEST_HOME="$HOME_DIR" --env LANES_DEBUG_OFFSCREEN=1 \
    --env LANES_DEBUG_STATE_FILE="$DEMO/state.json" --env LANES_DEBUG_ACTION_FILE="$DEMO/act" "$APP"
  for _ in $(seq 30); do sleep 0.5; PID="$(pgrep -f "$APP/Contents/MacOS/Lanes" || true)"; [ -n "$PID" ] && [ -s "$DEMO/state.json" ] && break; done
  sleep 3
}
ended() { echo "IT ENDED. What it said last ($DEMO/err.txt):"; grep -v '^$' "$DEMO/err.txt" | tail -40; exit 1; }
# Programs it started, that are still there now that it isn't.
left() { pgrep -f "$HOME_DIR/" || true; }

if [ "${1:-}" = quit ]; then
  ROUNDS="${2:-4}"; SEED="${3:-1}"; BAD=0
  for round in $(seq "$ROUNDS"); do
    rm -f "$DEMO/state.json"; open_it
    act "stress seconds=100 seed=$((SEED * 100 + round)) every=30 only=agents,panes"
    sleep "$((6 + (SEED * 7 + round * 5) % 9))"; alive || ended
    if [ $((round % 2)) = 1 ]; then how="quit at $(date -u +%T)"; act "quit"; for _ in $(seq 30); do sleep 0.5; alive || break; done; alive && { echo "IT DIDN'T QUIT in 15 s"; BAD=1; kill -9 "$PID"; }
    else how="killed at $(date -u +%T)"; kill -9 "$PID"; fi
    sleep 3; LEFT="$(left)"; COUNT="$(printf %s "$LEFT" | grep -c . || true)"
    [ "$COUNT" = 0 ] || { ps -o pid=,etime=,command= -p "$(printf %s "$LEFT" | tr '\n' ',')" | cut -c1-200; kill $LEFT 2>/dev/null || true; BAD=1; }
    rm -f "$DEMO/state.json" "$DEMO/check.txt"; open_it; act "stressCheck"
    for _ in $(seq 40); do sleep 0.5; [ -s "$DEMO/check.txt" ] && break; done
    SAID="$(cat "$DEMO/check.txt" 2>/dev/null || echo "it didn't say: it may hang")"; echo "round $round, $how: $COUNT programs left; $SAID"
    case "$SAID" in *LOST*|*hang*|*"NOT AS"*) BAD=1 ;; esac
    kill "$PID"; sleep 1.5
  done
  exit "$BAD"
fi

open_it
echo "open, pid $PID, $(memory)"
for n in 1 2 3 4 5 6 7 8; do printf 'newSession account=Work folder=%s rc=0\n' "$HOME_DIR/projects/p$n"; done > "$DEMO/act"; sleep 3
{ for n in 1 2 3 4 5 6 7 8; do echo "chatSend session=p$n text=Write at length"; done
  echo "select session=p1"; for n in 2 3 4; do echo "select session=p$n beside=1"; done; } > "$DEMO/act"; sleep 2
echo "stress seconds=${1:-45} seed=${2:-1}${3:+ only=$3}" > "$DEMO/act"
for _ in $(seq $((${1:-45} + 60))); do sleep 1; alive || ended; [ -s "$DEMO/stress.txt" ] && break; done
SAID="$(cat "$DEMO/stress.txt" 2>/dev/null || echo "it hasn't finished: it may HANG")"
echo "still there, $(memory); $SAID"
kill "$PID"; sleep 2; LEFT="$(left)"; [ -z "$LEFT" ] || { echo "PROGRAMS LEFT:"; ps -o pid=,etime=,command= -p "$(printf %s "$LEFT" | tr '\n' ',')" | cut -c1-200; kill $LEFT 2>/dev/null || true; }
case "$SAID" in *LOST*|*HANG*|*"NOT AS"*) exit 1 ;; esac
