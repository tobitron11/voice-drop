APP_NAME   := Voice Drop
BUNDLE     := build/$(APP_NAME).app
BIN_NAME   := VoiceDrop
INSTALL_DIR := $(HOME)/Applications

.PHONY: all build test app install clean

all: app

build:
	swift build -c release

test:
	swift test

app: build
	rm -rf "$(BUNDLE)"
	mkdir -p "$(BUNDLE)/Contents/MacOS" "$(BUNDLE)/Contents/Resources"
	cp "$$(swift build -c release --show-bin-path)/$(BIN_NAME)" "$(BUNDLE)/Contents/MacOS/$(BIN_NAME)"
	install_name_tool -delete_rpath "$(CURDIR)/Vendor/transcribe-cpp/lib" "$(BUNDLE)/Contents/MacOS/$(BIN_NAME)"
	cp Resources/Info.plist "$(BUNDLE)/Contents/Info.plist"
	plutil -lint "$(BUNDLE)/Contents/Info.plist"
	mkdir -p "$(BUNDLE)/Contents/Frameworks" "$(BUNDLE)/Contents/Resources/Licenses"
	cp Vendor/transcribe-cpp/lib/*.dylib "$(BUNDLE)/Contents/Frameworks/"
	cp Vendor/transcribe-cpp/licenses/* "$(BUNDLE)/Contents/Resources/Licenses/"
	cp Vendor/transcribe-cpp/swift/LICENSE "$(BUNDLE)/Contents/Resources/Licenses/LICENSE.transcribe-cpp-swift"
	cp -R Resources/de.lproj Resources/en.lproj "$(BUNDLE)/Contents/Resources/"
	for lib in "$(BUNDLE)"/Contents/Frameworks/*.dylib; do codesign --force --sign - "$$lib"; done
	codesign --force --sign - "$(BUNDLE)"
	codesign --verify --strict "$(BUNDLE)"
	@echo "Built $(BUNDLE)"

install: app
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	cp -R "$(BUNDLE)" "$(INSTALL_DIR)/"
	@echo ""
	@echo "Installed $(INSTALL_DIR)/$(APP_NAME).app"
	@echo ""
	@echo "Start it:          open \"$(INSTALL_DIR)/$(APP_NAME).app\""
	@echo "Start at login:    System Settings > General > Login Items > Open at Login > + > $(APP_NAME)"
	@echo "  or from a shell: osascript -e 'tell application \"System Events\" to make login item at end with properties {path:\"$(INSTALL_DIR)/$(APP_NAME).app\", hidden:true}'"
	@echo ""
	@echo "If it was running, quit it from the menu bar and open it again."

clean:
	rm -rf build .build
