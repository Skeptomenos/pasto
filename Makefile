.PHONY: generate build build-debug test clean install dmg screenshots bump-version locales-export locales-import locales-status

PROJECT_NAME = PestoClipboard
APP_NAME = Pasto
PROJECT_DIR = PestoClipboard
BUILD_DIR = build
PROJECT_SPEC = $(PROJECT_DIR)/project.yml
VERSION ?= $(shell git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || echo "dev")
DMG_NAME = Pasto-$(VERSION).dmg

# Generate the Xcode project from project.yml (the source of truth).
# The .xcodeproj is not committed; regenerate it before any build.
generate:
	xcodegen generate --spec $(PROJECT_SPEC)

build: generate
	xcodebuild -project $(PROJECT_DIR)/$(PROJECT_NAME).xcodeproj \
		-scheme $(PROJECT_NAME) \
		-configuration Release \
		-derivedDataPath $(BUILD_DIR) \
		build

build-debug: generate
	xcodebuild -project $(PROJECT_DIR)/$(PROJECT_NAME).xcodeproj \
		-scheme $(PROJECT_NAME) \
		-configuration Debug \
		-derivedDataPath $(BUILD_DIR) \
		build

test: generate
	xcodebuild test \
		-project $(PROJECT_DIR)/$(PROJECT_NAME).xcodeproj \
		-scheme $(PROJECT_NAME) \
		-configuration Debug \
		-derivedDataPath $(BUILD_DIR)

install: build
	rm -rf "/Applications/$(APP_NAME).app"
	cp -R "$(BUILD_DIR)/Build/Products/Release/$(APP_NAME).app" /Applications/
	@mkdir -p "$(HOME)/.local/bin"
	@ln -sf "/Applications/$(APP_NAME).app/Contents/MacOS/pasto-cli" "$(HOME)/.local/bin/pasto"
	@echo "Installed /Applications/$(APP_NAME).app and linked $(HOME)/.local/bin/pasto"

dmg: generate
	@echo "Building Universal (arm64 + x86_64) Release for DMG: $(DMG_NAME)"
	xcodebuild -project $(PROJECT_DIR)/$(PROJECT_NAME).xcodeproj \
		-scheme $(PROJECT_NAME) \
		-configuration Release \
		-derivedDataPath $(BUILD_DIR) \
		ARCHS="arm64 x86_64" \
		ONLY_ACTIVE_ARCH=NO \
		build
	@rm -rf dmg-contents "$(DMG_NAME)"
	@mkdir -p dmg-contents
	@cp -R "$(BUILD_DIR)/Build/Products/Release/$(APP_NAME).app" dmg-contents/
	@if command -v create-dmg &> /dev/null; then \
		create-dmg \
			--volname "Pasto" \
			--volicon "PestoClipboard/PestoClipboard/Assets.xcassets/AppIcon.appiconset/icon_512x512.png" \
			--window-pos 200 120 \
			--window-size 600 400 \
			--icon-size 100 \
			--icon "$(APP_NAME).app" 150 185 \
			--hide-extension "$(APP_NAME).app" \
			--app-drop-link 450 185 \
			"$(DMG_NAME)" \
			dmg-contents/ || true; \
	fi
	@if [ ! -f "$(DMG_NAME)" ]; then \
		ln -sf /Applications dmg-contents/Applications; \
		hdiutil create -volname "Pasto" -srcfolder dmg-contents -ov -format UDZO "$(DMG_NAME)"; \
	fi
	@rm -rf dmg-contents
	@echo "Created: $(DMG_NAME)"
	@shasum -a 256 "$(DMG_NAME)"

clean:
	rm -rf $(BUILD_DIR) dmg-contents *.dmg

screenshots: install
	@RAW_DIR="/tmp/pasto-readme-raw"; \
	rm -rf "$$RAW_DIR" && mkdir -p "$$RAW_DIR"; \
	"/Applications/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)" --demo-showcase --demo-light --export-screenshots "$$RAW_DIR"; \
	"/Applications/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)" --demo-showcase --demo-dark --demo-search --demo-quicklook --demo-stack --demo-settings --export-screenshots "$$RAW_DIR"; \
	"/Applications/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)" --demo-showcase --demo-light --demo-quicklook --demo-stack --demo-settings --export-screenshots "$$RAW_DIR/light-modals"; \
	swift scripts/compose_readme_media.swift; \
	rm -rf "$$RAW_DIR"

# Bump version: make bump-version V=0.0.4
bump-version:
ifndef V
	$(error V is required. Usage: make bump-version V=0.0.4)
endif
	@sed -i '' 's/MARKETING_VERSION: .*/MARKETING_VERSION: "$(V)"/' $(PROJECT_SPEC)
	@$(MAKE) generate
	@echo "Version bumped to $(V)"
	@echo ""
	@echo "Next steps:"
	@echo "  git add -A && git commit -m 'Bump version to $(V)'"
	@echo "  git tag v$(V) && git push origin main --tags"

# Localization management
locales-export:
	@./scripts/xcstrings.py export

locales-import:
	@./scripts/xcstrings.py import

locales-status:
	@./scripts/xcstrings.py status
