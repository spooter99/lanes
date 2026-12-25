# Sourced by the build scripts and the Makefile.
#
# Swift's tests and universal builds need Xcode's developer tools. On a Mac
# whose active developer tools are only the Command Line Tools, this points
# the build at an installed Xcode for this shell only. It never changes the
# Mac's own `xcode-select` setting.
if [ -z "${DEVELOPER_DIR:-}" ]; then
  if ! xcrun --find xcodebuild >/dev/null 2>&1; then
    for candidate in /Applications/Xcode.app /Applications/Xcode-beta.app; do
      if [ -d "$candidate/Contents/Developer" ]; then
        export DEVELOPER_DIR="$candidate/Contents/Developer"
        break
      fi
    done
  fi
fi

# The app's identifier. Change it here (and only here) if your team uses another domain.
BUNDLE_ID="${BUNDLE_ID:-com.jtttsolutions.lanes}"
