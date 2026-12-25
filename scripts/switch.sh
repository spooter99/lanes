#!/bin/bash
# Puts the Lanes built here in place of the one in Applications, and can put the old one back.
# Run it from Terminal, not from a terminal inside Lanes (Lanes has to close).
#
#   scripts/switch.sh         waits until you quit Lanes, keeps the old app and Lanes' lists,
#                             puts the new one in and opens it
#   scripts/switch.sh back    the other way round; conversations started since stay listed
#
# It never quits Lanes itself, and touches only the app and Lanes' own lists: never an account.
set -euo pipefail
cd "$(dirname "$0")/.."
readonly NEW="${NEW:-$PWD/build/release/Lanes.app}"
readonly APPS="${APPS:-/Applications}"
readonly DATA="${DATA:-$HOME/Library/Application Support/Lanes}"
readonly KEPT="${KEPT:-$HOME/Library/Application Support/Lanes before 0.11}"
readonly APP="$APPS/Lanes.app"
readonly LISTS="accounts.json sessions.json sharing-state.json usage.json schedules.json"

say() { printf '%s\n' "$*"; }
version() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1/Contents/Info.plist"; }
running() { ps -axo pid=,comm= | grep -F " $APP/Contents/MacOS/Lanes" | grep -qv lanes-keeper; }

inside_lanes() {
  local p=$$
  while [ "${p:-1}" -gt 1 ]; do
    case "$(ps -o comm= -p "$p")" in "$APP/Contents/MacOS/"*) return 0 ;; esac
    p="$(ps -o ppid= -p "$p" | tr -d ' ')"
  done
  return 1
}

wait_for_quit() {
  running || return 0
  say "Quit Lanes when your sessions are at a good point (Command-Q in Lanes)."
  say "This waits, and carries on by itself. Control-C here stops it with nothing changed."
  while running; do sleep 1; done
  sleep 2 # The last sessions finish saving.
}

# Puts $1 in Applications; the one that's there goes only once the new copy is complete.
install_app() {
  local fresh="$APPS/.Lanes-new.app"
  if [ -e "$fresh" ]; then rm -r -- "$fresh"; fi
  ditto "$1" "$fresh"
  codesign --verify --strict "$fresh"
  if [ -e "$APP" ]; then rm -r -- "$APP"; fi
  mv "$fresh" "$APP"
  # So macOS looks at its icon again.
  touch "$APP"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null || true
}

keep_lists() { # $1: a folder
  mkdir -p "$1"; chmod 700 "$KEPT" "$1"
  local f
  for f in $LISTS; do if [ -f "$DATA/$f" ]; then cp -p "$DATA/$f" "$1/$f"; fi; done
}

if inside_lanes; then say "This terminal is inside Lanes, which has to close. Run this in Terminal instead."; exit 1; fi

case "${1:-}" in
"")
  [ -d "$NEW" ] || { say "There's no new Lanes at $NEW. Build it first: make release"; exit 1; }
  codesign --verify --strict "$NEW"
  if [ -d "$APP" ]; then
    old="$(version "$APP")"
    say "Lanes $old is in Applications; Lanes $(version "$NEW") goes in its place."
    wait_for_quit
    mkdir -p "$KEPT"; chmod 700 "$KEPT"
    # The first switch keeps the old app and lists; another build later leaves those alone.
    if [ ! -f "$KEPT/Lanes.zip" ]; then
      keep_lists "$KEPT/lists"
      ditto -c -k --keepParent "$APP" "$KEPT/Lanes-part.zip"
      unzip -tqq "$KEPT/Lanes-part.zip"
      mv "$KEPT/Lanes-part.zip" "$KEPT/Lanes.zip"
      printf '%s' "$old" > "$KEPT/version.txt"
    fi
  fi
  install_app "$NEW"
  say "Lanes $(version "$APP") is in place. The old one is kept in: $KEPT"
  ;;
back)
  [ -f "$KEPT/Lanes.zip" ] || { say "There's no older Lanes kept in $KEPT."; exit 1; }
  say "Lanes $(cat "$KEPT/version.txt") goes back in place."
  wait_for_quit
  keep_lists "$KEPT/lists from the newer one"
  unpacked="$(mktemp -d "$KEPT/unpack.XXXXXX")"
  ditto -x -k "$KEPT/Lanes.zip" "$unpacked"
  install_app "$unpacked/Lanes.app"
  rm -r -- "$unpacked"
  # 0.10 kept a bare list of conversations: give it today's, so nothing started since is missing.
  if [ "$(plutil -extract version raw -o - "$DATA/sessions.json" 2>/dev/null || true)" = 2 ]; then
    plutil -extract sessions json -o "$DATA/sessions.json.part" "$DATA/sessions.json"
    chmod 600 "$DATA/sessions.json.part"
    mv "$DATA/sessions.json.part" "$DATA/sessions.json"
  fi
  say "Done."
  ;;
*) sed -n '2,11p' "$0"; exit 1 ;;
esac
if [ -z "${NO_OPEN:-}" ]; then open "$APP"; fi
