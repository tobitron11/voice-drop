APP_NAME   := Voice Drop
BUNDLE     := build/$(APP_NAME).app
BIN_NAME   := VoiceDrop
# Extra flags for swift build, e.g. SWIFT_FLAGS=--disable-sandbox inside Homebrew's sandbox.
SWIFT_FLAGS ?=
INSTALL_DIR := /Applications
OLD_INSTALL_DIR := $(HOME)/Applications
# A stable signing identity keeps macOS permissions across rebuilds; ad-hoc ("-") is the fallback.
SIGN_NAME  := Voice Drop Local Signing
SIGN_ID    := $(shell security find-identity -p codesigning 2>/dev/null | grep -q '"$(SIGN_NAME)"' && echo "$(SIGN_NAME)" || echo -)

.PHONY: all build test app install clean icon signing-cert

all: app

build:
	swift build -c release $(SWIFT_FLAGS)

test:
	swift test

app: build
	rm -rf "$(BUNDLE)"
	mkdir -p "$(BUNDLE)/Contents/MacOS" "$(BUNDLE)/Contents/Resources"
	cp "$$(swift build -c release $(SWIFT_FLAGS) --show-bin-path)/$(BIN_NAME)" "$(BUNDLE)/Contents/MacOS/$(BIN_NAME)"
	install_name_tool -delete_rpath "$(CURDIR)/Vendor/transcribe-cpp/lib" "$(BUNDLE)/Contents/MacOS/$(BIN_NAME)"
	cp Resources/Info.plist "$(BUNDLE)/Contents/Info.plist"
	plutil -lint "$(BUNDLE)/Contents/Info.plist"
	mkdir -p "$(BUNDLE)/Contents/Frameworks" "$(BUNDLE)/Contents/Resources/Licenses"
	cp Vendor/transcribe-cpp/lib/*.dylib "$(BUNDLE)/Contents/Frameworks/"
	cp Vendor/transcribe-cpp/licenses/* "$(BUNDLE)/Contents/Resources/Licenses/"
	cp Vendor/transcribe-cpp/swift/LICENSE "$(BUNDLE)/Contents/Resources/Licenses/LICENSE.transcribe-cpp-swift"
	cp LICENSE "$(BUNDLE)/Contents/Resources/Licenses/LICENSE.voice-drop"
	cp THIRD_PARTY_NOTICES.md "$(BUNDLE)/Contents/Resources/Licenses/"
	cp -R Resources/de.lproj Resources/en.lproj "$(BUNDLE)/Contents/Resources/"
	cp Resources/AppIcon.icns "$(BUNDLE)/Contents/Resources/AppIcon.icns"
	for lib in "$(BUNDLE)"/Contents/Frameworks/*.dylib; do codesign --force --sign "$(SIGN_ID)" "$$lib"; done
	codesign --force --sign "$(SIGN_ID)" "$(BUNDLE)"
	codesign --verify --strict "$(BUNDLE)"
	@if [ "$(SIGN_ID)" = "-" ]; then echo "Signed ad-hoc: macOS asks for permissions again after each build. Run 'make signing-cert' once to fix that."; else echo "Signed with \"$(SIGN_ID)\""; fi
	@echo "Built $(BUNDLE)"

install: app
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	cp -R "$(BUNDLE)" "$(INSTALL_DIR)/"
	@if [ -d "$(OLD_INSTALL_DIR)/$(APP_NAME).app" ]; then rm -rf "$(OLD_INSTALL_DIR)/$(APP_NAME).app"; echo "Removed the old copy in $(OLD_INSTALL_DIR)"; fi
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo ""
	@echo "Installed $(INSTALL_DIR)/$(APP_NAME).app"
	@echo ""
	@echo "Start it:          open \"$(INSTALL_DIR)/$(APP_NAME).app\""
	@echo "Start at login:    System Settings > General > Login Items > Open at Login > + > $(APP_NAME)"
	@echo "  or from a shell: osascript -e 'tell application \"System Events\" to make login item at end with properties {path:\"$(INSTALL_DIR)/$(APP_NAME).app\", hidden:true}'"
	@echo ""
	@echo "If it was running, quit it from the menu bar and open it again."

# Re-renders Resources/AppIcon.icns from Scripts/make-icon.swift.
icon:
	rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
	swift Scripts/make-icon.swift build/icon_1024.png
	for s in 16 32 128 256 512; do \
	  sips -z $$s $$s build/icon_1024.png --out build/AppIcon.iconset/icon_$${s}x$${s}.png >/dev/null; \
	  sips -z $$((s*2)) $$((s*2)) build/icon_1024.png --out build/AppIcon.iconset/icon_$${s}x$${s}@2x.png >/dev/null; \
	done
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns

signing-cert:
	Scripts/make-signing-cert.sh

clean:
	rm -rf build .build
