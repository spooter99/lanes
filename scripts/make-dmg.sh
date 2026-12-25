#!/bin/bash
# Packs build/Lanes.app into build/Lanes-<version>.dmg, with an Applications
# shortcut and the install guide. Run `make app` first (or `make dmg`).
#
# To sign and notarize for sharing (needs the team's Developer ID certificate in
# the Keychain and a notarytool profile; see AGENTS.md):
#   SIGN_IDENTITY="Developer ID Application: … (TEAMID)" NOTARY_PROFILE=lanes make dmg
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

VERSION="$(tr -d '[:space:]' < VERSION)"
OUT_DIR="${OUT_DIR:-build}"
APP="$OUT_DIR/Lanes.app"
DMG="$OUT_DIR/Lanes-$VERSION.dmg"
STAGE="$OUT_DIR/dmg-stage"

# A released number always means the same code: a new build to share needs a new number.
if tagged="$(git rev-parse -q --verify "refs/tags/v$VERSION^{commit}" 2>/dev/null)" \
   && { [ "$tagged" != "$(git rev-parse HEAD)" ] || [ -n "$(git status --porcelain)" ]; }; then
  echo "Version $VERSION is already released, and this code is different. Raise VERSION and add it to CHANGELOG.md." >&2
  exit 1
fi

[ -d "$APP" ] || { echo "No $APP. Run make app first." >&2; exit 1; }

if [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "Notarizing the app…"
  ditto -c -k --keepParent "$APP" "$OUT_DIR/Lanes-notarize.zip"
  xcrun notarytool submit "$OUT_DIR/Lanes-notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$OUT_DIR/Lanes-notarize.zip"
fi

if [ -d "$STAGE" ]; then rm -r -- "$STAGE"; fi
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp INSTALL.md "$STAGE/Read Me First.md"
rm -f "$DMG"
hdiutil create -volname "Lanes $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -r -- "$STAGE"

if [ -n "${SIGN_IDENTITY:-}" ] && [ "$SIGN_IDENTITY" != "-" ]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "Notarizing the DMG…"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
  fi
fi
echo "Built $DMG"
