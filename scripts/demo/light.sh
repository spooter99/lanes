#!/bin/bash
# How light Lanes is, away from real accounts (as review.sh does): what it takes from this Mac while nothing
# goes on, while four agents work at once, in long chats, and after a lot of use. Measure a release build:
#
#   scripts/demo/light.sh build            a release build in build/light
#   scripts/demo/light.sh start [HOME]     opens it on a new big home (make-big-home.py), or on HOME
#   scripts/demo/light.sh cost SECONDS WORDS…     what it takes now (cost.py)
#   scripts/demo/light.sh act "line" ["line"…]    debug actions (AGENTS.md)
#   scripts/demo/light.sh said             what pulse, timed, models and churn found (DebugPulse.swift)
#   scripts/demo/light.sh asked            how often each program was started since the last time, and with what
#   scripts/demo/light.sh sample NAME [SECONDS]   where its time goes: $LIGHT/NAME.sample
#   scripts/demo/light.sh all [PART…]      a line for each thing it does, on a new big home (about seven minutes):
#                                          quiet, open, writing, printing, long, many (all of them unless given)
#   scripts/demo/light.sh pid | stop
set -euo pipefail
cd "$(dirname "$0")/../.."
KEY="$(printf %s "$PWD" | shasum | cut -c1-8)"; LIGHT="${LIGHT:-${TMPDIR:-/tmp}/lanes-light-$KEY}"; mkdir -p "$LIGHT"
APP="${APP:-$PWD/build/light/Lanes.app}"; PAT="$APP/Contents/MacOS/Lanes"
pid() { pgrep -f "$PAT" | head -1; }
case "${1:-}" in
build) BUNDLE_ID="com.example.lanes-light-$KEY" CONFIG=release ARCHS="$(uname -m)" OUT_DIR=build/light nice -n 5 scripts/build-app.sh 2>&1 | grep -E "error:|Built" || true ;;
start)
  if [ -n "${2:-}" ]; then HOME_DIR="$2"; else
    HOME_DIR="$LIGHT/home-$(date +%H%M%S)"; python3 scripts/demo/make-big-home.py "$HOME_DIR"
    # Each program says when it's started, and with what.
    mkdir "$HOME_DIR/.local/own"
    for program in claude codex grok agy gh; do
      mv "$HOME_DIR/.local/bin/$program" "$HOME_DIR/.local/own/$program"
      printf '#!/bin/sh\necho "%s $1 $2" >> "%s/started.txt"\nexec "%s/.local/own/%s" "$@"\n' "$program" "$LIGHT" "$HOME_DIR" "$program" > "$HOME_DIR/.local/bin/$program"
      chmod 755 "$HOME_DIR/.local/bin/$program"
    done
    echo "export DEMO_CODEX_PACE=${PACE:-1} DEMO_GROK_PACE=${PACE:-1} DEMO_AGY_PACE=${PACE:-1}" >> "$HOME_DIR/.zshrc"
  fi
  printf %s "$HOME_DIR" > "$LIGHT/home.txt"; : > "$LIGHT/act"; : > "$LIGHT/started.txt"; : > "$LIGHT/pulse.txt"
  open -g -n --stderr "$LIGHT/err.txt" --env LANES_TEST_HOME="$HOME_DIR" --env LANES_DEBUG_OFFSCREEN=1 --env LANES_DEBUG_ACTION_FILE="$LIGHT/act" "$APP"
  sleep 4; echo "open, pid $(pid), home $HOME_DIR" ;;
cost) python3 scripts/demo/cost.py "$(pid)" "${@:2}" ;;
act) shift; printf '%s\n' "$@" > "$LIGHT/act"; sleep 1.7 ;;
said) cat "$LIGHT/pulse.txt" ;;
asked) sort "$LIGHT/started.txt" | uniq -c | sort -rn; : > "$LIGHT/started.txt" ;;
sample) sample "$(pid)" "${3:-5}" -mayDie -file "$LIGHT/$2.sample" >/dev/null 2>&1; echo "$LIGHT/$2.sample" ;;
all)
  shift; [ $# -gt 0 ] || set -- quiet open writing printing long many
  LINES="$LIGHT/lines.txt"; : > "$LINES"
  act() { printf '%s\n' "$@" > "$LIGHT/act"; sleep 1.7; }
  cost() { python3 scripts/demo/cost.py "$(pid)" "$@" | tee -a "$LINES"; }
  # A message to a new conversation, and what it takes from its third second on, with how long a click waits.
  during() { local name="$1" seconds="$2"; shift 2; act "$@"; sleep 1.5; act "pulse on=1"; cost "$seconds" "$name"; act "pulse on=0 name=$(printf %s "$name" | tr ' ' '_')"; }
  close() { for name in "$@"; do echo "stop session=$name"; done > "$LIGHT/act"; sleep 3; }
  "$0" start; H="$(cat "$LIGHT/home.txt")"; P="$H/projects"; sleep 14
  for part in "$@"; do case "$part" in
  quiet)
    : > "$LIGHT/started.txt"; cost 30 "Nothing open, half a minute"; "$0" asked | sed 's/^/    /' | tee -a "$LINES" ;;
  open)
    act "startMaker maker=codex folder=$P/p1 text=Hello" "startMaker maker=grok folder=$P/p2 text=Hello" "startMaker maker=google folder=$P/p3 text=Hello" "newSession account=Work folder=$P/p4 rc=0"
    sleep 9; act "select session=p1" "select session=p2 beside=1" "select session=p3 beside=1" "select session=p4 beside=1"; sleep 12
    cost 12 "Four agents side by side, quiet"; act "models session=p1 times=5"; sleep 5; cost 5 "The same, a moment later"; close p1 p2 p3 p4 ;;
  writing)
    during "Codex works, without a word" 8 "startMaker maker=codex folder=$P/p3 text=Slowly"; close p3
    during "Codex writes" 8 "startMaker maker=codex folder=$P/p1 text=Write at length"; sleep 4; close p1
    during "Grok writes" 7 "startMaker maker=grok folder=$P/p2 text=Write at length"; sleep 4; close p2
    act "newSession account=Work folder=$P/p4 rc=0"; sleep 4; during "Claude writes" 12 "chatSend session=p4 text=Write at length"; close p4
    act "startMaker maker=codex folder=$P/p5 text=Hello" "startMaker maker=grok folder=$P/p6 text=Hello" "startMaker maker=google folder=$P/p7 text=Hello" "newSession account=Work folder=$P/p8 rc=0"
    sleep 8; act "select session=p5" "select session=p6 beside=1" "select session=p7 beside=1" "select session=p8 beside=1"
    during "Four write side by side" 7 "chatSend session=p5 text=Write at length" "chatSend session=p6 text=Write at length" "chatSend session=p7 text=Write at length" "chatSend session=p8 text=Write at length"; close p5 p6 p7 p8 ;;
  printing)
    for maker in codex grok; do
      during "$maker prints 50 MB" 6 "startMaker maker=$maker folder=$P/p1 text=Print a lot"; sleep 6; close p1
      during "$maker in small pieces" 8 "startMaker maker=$maker folder=$P/p2 text=In small pieces"; sleep 6; close p2
    done ;;
  long)
    act "timed session=x1"; sleep 4; act "timed session=x2"; sleep 3; act "timed session=long"; sleep 3; act "timed session=x1"; sleep 2; act "timed page=projects"; sleep 2
    act "project name=Everything"; sleep 6; cost 8 "A project with twelve chats, open"
    act "timed session=x1"; sleep 3; cost 8 "A chat of 5,000 items, quiet"
    during "Codex writes in it" 7 "chatSend session=x1 text=Write at length"; sleep 4; close x1 ;;
  many)
    cost 2 "Before fifty conversations"; act "churn times=50 folder=$P/p3 text=Make a page"
    for _ in $(seq 200); do sleep 2; grep -q conversations: "$LIGHT/pulse.txt" && break; done
    act "newSessionPage"; sleep 8; cost 5 "After fifty, opened and closed" ;;
  esac; done
  sed 's/^/    /' "$LIGHT/pulse.txt" | tee -a "$LINES"; "$0" stop ;;
pid) pid ;;
stop) for p in $(pgrep -f "$PAT" || true); do kill "$p"; done; sleep 1; echo "closed" ;;
*) sed -n '2,16p' "$0" ;;
esac
