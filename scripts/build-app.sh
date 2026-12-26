#!/bin/bash
# Builds build/Lanes.app.
#
#   ARCHS="arm64 x86_64"   the default: one app for Apple silicon and Intel
#   ARCHS=arm64            a quicker build for this Mac only
#   OUT_DIR=build/release  where the app goes (default build/; must be inside build/)
#   SIGN_IDENTITY="Developer ID Application: …"   signs for sharing (see AGENTS.md);
#                          the default "-" signs ad hoc, which is enough on this Mac.
#   PREVIEW=1              "Lanes Preview": runs beside the Lanes you use, with its own data
#                          (AppPaths.previewOf). `make preview` builds it.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
NAME=Lanes
if [ "${PREVIEW:-}" = 1 ]; then NAME="Lanes Preview"; BUNDLE_ID="$BUNDLE_ID.preview"; fi

CONFIG="${CONFIG:-release}"
ARCHS="${ARCHS:-arm64 x86_64}"
VERSION="$(tr -d '[:space:]' < VERSION)"
# From the version, so it only goes up, and every copy of the code gives the same one: 0.11.3 is 1103.
BUILD_NUMBER="${BUILD_NUMBER:-$(echo "$VERSION" | awk -F. '{ print $1 * 10000 + $2 * 100 + $3 }')}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

# One build per chip, joined with lipo. (Building both at once switches SwiftPM to
# Xcode's build system, which can't resolve SwiftTerm's build-info plugin.)
binaries=()
keepers=()
tools=()
BIN_DIR=""
# Newer Swift tools build every chip into the same folder: each one's programs are put aside at once.
ASIDE="$(mktemp -d "${TMPDIR:-/tmp}/lanes-build.XXXXXX")"
trap 'rm -r -- "$ASIDE"' EXIT
for a in $ARCHS; do
  triple="$a-apple-macosx14.0"
  swift build -c "$CONFIG" --triple "$triple" --product Lanes
  swift build -c "$CONFIG" --triple "$triple" --product lanes-keeper
  swift build -c "$CONFIG" --triple "$triple" --product lanes-tools
  dir="$(swift build -c "$CONFIG" --triple "$triple" --show-bin-path)"
  cp "$dir/Lanes" "$ASIDE/Lanes-$a"
  cp "$dir/lanes-keeper" "$ASIDE/lanes-keeper-$a"
  cp "$dir/lanes-tools" "$ASIDE/lanes-tools-$a"
  binaries+=("$ASIDE/Lanes-$a")
  keepers+=("$ASIDE/lanes-keeper-$a")
  tools+=("$ASIDE/lanes-tools-$a")
  BIN_DIR="${BIN_DIR:-$dir}"
done

# OUT_DIR lets a release build go somewhere else than the copy you may be running.
OUT_DIR="${OUT_DIR:-build}"
case "$OUT_DIR" in build|build/*) ;; *) echo "OUT_DIR must be inside build/" >&2; exit 1 ;; esac
readonly APP="$OUT_DIR/$NAME.app"
mkdir -p "$OUT_DIR"
if [ -d "$APP" ]; then
  rm -r -- "$APP"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
if [ "${#binaries[@]}" -gt 1 ]; then
  lipo -create "${binaries[@]}" -output "$APP/Contents/MacOS/Lanes"
  lipo -create "${keepers[@]}" -output "$APP/Contents/MacOS/lanes-keeper"
  lipo -create "${tools[@]}" -output "$APP/Contents/MacOS/lanes-tools"
else
  cp "${binaries[0]}" "$APP/Contents/MacOS/Lanes"
  cp "${keepers[0]}" "$APP/Contents/MacOS/lanes-keeper"
  cp "${tools[0]}" "$APP/Contents/MacOS/lanes-tools"
fi
sed -e "s/@VERSION@/$VERSION/g" -e "s/@BUILD@/$BUILD_NUMBER/g" -e "s/@BUNDLE_ID@/$BUNDLE_ID/g" \
    Support/Info.plist > "$APP/Contents/Info.plist"
if [ "$NAME" != Lanes ]; then
  for key in CFBundleName CFBundleDisplayName; do /usr/libexec/PlistBuddy -c "Set :$key $NAME" "$APP/Contents/Info.plist"; done
  /usr/libexec/PlistBuddy -c "Add :LanesPreview bool true" "$APP/Contents/Info.plist"
fi
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp LICENSE docs/LICENCES.md "$APP/Contents/Resources/"
cp Support/bin/* "$APP/Contents/Resources/bin/"
chmod 755 "$APP/Contents/Resources/bin/"*

# Resource bundles that Swift packages ship (SwiftTerm has some).
for bundle in "$BIN_DIR"/*.bundle; do
  if [ -e "$bundle" ]; then
    cp -R "$bundle" "$APP/Contents/Resources/"
  fi
done

# The small programs sign as Lanes itself, so macOS sees one app: a permission given to Lanes covers what they run.
# lanes-tools runs nothing and only talks to Lanes, so it may ask for nothing: no microphone, no camera, no other apps.
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - --options runtime --identifier "$BUNDLE_ID" "$APP/Contents/MacOS/lanes-tools"
  codesign --force --sign - --options runtime --identifier "$BUNDLE_ID" --entitlements Support/Lanes.entitlements "$APP/Contents/MacOS/lanes-keeper"
  codesign --force --sign - --options runtime --entitlements Support/Lanes.entitlements "$APP"
else
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp --identifier "$BUNDLE_ID" "$APP/Contents/MacOS/lanes-tools"
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp --identifier "$BUNDLE_ID" --entitlements Support/Lanes.entitlements "$APP/Contents/MacOS/lanes-keeper"
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp --entitlements Support/Lanes.entitlements "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP (version $VERSION, build $BUILD_NUMBER, $ARCHS, signed with: $SIGN_IDENTITY)"
