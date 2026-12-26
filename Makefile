# Lanes: everyday commands.
#   make test   run the unit tests, plus the tests against the real `claude` if it's installed
#   make app    build build/Lanes.app (Apple silicon and Intel, signed ad hoc)
#   make run    build for this Mac only, then open it
#   make release  build it for this Mac in build/release; scripts/switch.sh then puts it in Applications
#   make dmg    build the DMG to share (signing: see AGENTS.md)
#   make icon   redraw Support/AppIcon.icns and docs/icon.png from scripts/make-icon.swift (ICON=lanes or claude: earlier ones)
SHELL := /bin/bash
ENV := source scripts/env.sh &&

.PHONY: build test app run preview release dmg icon clean

build:
	@$(ENV) swift build

# On GitHub, whose Macs have three cores, the app's tests run one after another: they start dozens of programs at once.
test:
	@$(ENV) swift build --build-tests && (python3 Tests/keeper/test_keeper.py "$$(swift build --show-bin-path)/lanes-keeper" & keeper=$$!; \
	if [ -z "$$CI" ]; then swift test --skip-build; else swift test --skip-build --skip LanesTests && swift test --skip-build --no-parallel --filter LanesTests; fi && wait $$keeper)

app:
	@scripts/build-app.sh

run:
	@ARCHS="$$(uname -m)" scripts/build-app.sh && open build/Lanes.app

# "Lanes Preview": beside the Lanes you use, with its own data. It never changes your accounts' folders.
preview:
	@PREVIEW=1 ARCHS="$$(uname -m)" OUT_DIR=build/preview scripts/build-app.sh

# The Lanes to use every day, in build/release. scripts/switch.sh puts it in Applications.
release:
	@ARCHS="$$(uname -m)" OUT_DIR=build/release scripts/build-app.sh

# The release build goes to build/release, so it never replaces a copy you're running from build/.
dmg:
	@OUT_DIR=build/release scripts/build-app.sh && OUT_DIR=build/release scripts/make-dmg.sh

icon:
	@$(ENV) swift scripts/make-icon.swift Support $(ICON) && sips -Z 512 Support/AppIcon-1024.png --out docs/icon.png >/dev/null

clean:
	@$(ENV) swift package clean
	@if [ -d build ]; then rm -r -- build; fi
