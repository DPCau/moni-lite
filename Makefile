APP = MoniLite
DISPLAY_NAME = Moni Lite
SCHEME = Stats
BUNDLE_ID = com.dpcau.monilite
NOTARY_PROFILE ?= moni-lite-notary
NOTARY_ID ?=
# Apple Team ID used to expand the SMPrivilegedExecutables / SMAuthorizedClients team
# bindings. Left empty by default; `make release` refuses to build a signed, notarized
# release without it. For an ad-hoc signed local package (no certificate, Developer
# ID, or Team ID) use `make` / `make local` / `make build`.
DEVELOPMENT_TEAM ?=

PYTHON ?= python3
BUILD_PATH = $(CURDIR)/build
LOCAL_BUILD_PATH = $(CURDIR)/build/local
APP_PATH = $(BUILD_PATH)/$(APP).app
ZIP_PATH = $(BUILD_PATH)/$(APP).zip
WIDGET_PATH = $(BUILD_PATH)/$(APP).app/Contents/PlugIns/WidgetsExtension.appex

.SILENT: archive notarize sign verify require-team prepare-dmg prepare-dSYM clean next-version check history disk smc leveldb
.PHONY: local build release release-pipeline test-local test-smc archive notarize sign verify require-team prepare-dmg prepare-dSYM clean next-version check history open smc leveldb

.DEFAULT_GOAL := local
.NOTPARALLEL:

# --- LOCAL BUILD (default): ad-hoc signed local package, no Developer ID/Team --- #

# `make` and `make local` run a credential-free Release xcodebuild in an
# isolated temp source copy, strip the privileged SMC helper and Widgets
# extension, ad-hoc sign the remaining code and write build/local/MoniLite.app
# + MoniLite.zip.
local:
	@echo "==> make local / make build: ad-hoc signed local package (no Developer ID, certificate, Team ID, notarization, or Finder)"
	$(PYTHON) -B "$(CURDIR)/Kit/scripts/build_local.py" --repo-root "$(CURDIR)" --output-dir "$(LOCAL_BUILD_PATH)"

# `make build` was the signed release pipeline before; it is now an alias for
# `make local`. The signed, notarized release flow lives under `make release`.
build: local

test-local:
	$(PYTHON) -B "$(CURDIR)/Kit/scripts/test-local-build.py"
	bash "$(CURDIR)/Kit/scripts/test-menu-layout.sh"

# --- SIGNED RELEASE: requires DEVELOPMENT_TEAM before any version bump --- #

# `require-team` is checked first; only then does release-pipeline bump the
# build number, archive, notarize, staple, verify and open the output folder.
release: require-team
	@$(MAKE) -j1 --no-print-directory release-pipeline DEVELOPMENT_TEAM="$(DEVELOPMENT_TEAM)" NOTARY_PROFILE="$(NOTARY_PROFILE)" NOTARY_ID="$(NOTARY_ID)"

release-pipeline: require-team test-smc clean next-version archive notarize sign verify prepare-dmg prepare-dSYM open

# --- MAIN WORLFLOW FUNCTIONS --- #

require-team:
	if [ -z "$(DEVELOPMENT_TEAM)" ]; then \
		echo "ERROR: DEVELOPMENT_TEAM is required for the signed, notarized release flow (make release)."; \
		echo "       Usage: make release DEVELOPMENT_TEAM=YOURTEAMID"; \
		echo "       For an ad-hoc signed local package (no certificate or Team ID) run: make local (or make build)"; \
		exit 1; \
	fi
	if ! printf '%s\n' "$(DEVELOPMENT_TEAM)" | grep -Eq '^[A-Za-z0-9]{10}$$'; then \
		echo "ERROR: DEVELOPMENT_TEAM must be a 10-character alphanumeric Apple Team ID."; \
		exit 1; \
	fi

archive: require-team test-smc clean
	osascript -e 'display notification "Exporting application archive..." with title "Build $(DISPLAY_NAME)"'
	echo "Exporting application archive..."

	xcodebuild \
		-scheme $(SCHEME) \
		-destination 'platform=OS X,arch=x86_64' \
		-configuration Release archive \
		-archivePath "$(BUILD_PATH)/$(APP).xcarchive" \
		DEVELOPMENT_TEAM="$(DEVELOPMENT_TEAM)" \
		"DEVELOPMENT_TEAM[sdk=macosx*]=$(DEVELOPMENT_TEAM)"

	echo "Application built, starting the export archive..."

	cp "$(CURDIR)/exportOptions.plist" "$(BUILD_PATH)/exportOptions.plist"
	/usr/libexec/PlistBuddy -c "Add :teamID string $(DEVELOPMENT_TEAM)" "$(BUILD_PATH)/exportOptions.plist"

	xcodebuild -exportArchive \
		-exportOptionsPlist "$(BUILD_PATH)/exportOptions.plist" \
		-archivePath "$(BUILD_PATH)/$(APP).xcarchive" \
		-exportPath "$(BUILD_PATH)"

	python3 -B "$(CURDIR)/Kit/scripts/verify-team-binding.py" --app "$(APP_PATH)" --expected-team "$(DEVELOPMENT_TEAM)" || { echo "ERROR: app/helper team binding is invalid"; exit 1; }

	ditto -c -k --keepParent "$(APP_PATH)" "$(ZIP_PATH)"

	echo "Project archived successfully"

notarize:
	osascript -e 'display notification "Submitting app for notarization..." with title "Build $(DISPLAY_NAME)"'
	echo "Submitting app for notarization..."

	xcrun notarytool submit --keychain-profile "$(NOTARY_PROFILE)" --wait "$(ZIP_PATH)"

	echo "$(DISPLAY_NAME) successfully notarized"

sign:
	osascript -e 'display notification "Stapling the $(DISPLAY_NAME)..." with title "Build $(DISPLAY_NAME)"'
	echo "Going to staple an application..."

	xcrun stapler staple "$(APP_PATH)"
	spctl -a -t exec -vvv "$(APP_PATH)"

	osascript -e 'display notification "$(DISPLAY_NAME) successfully stapled" with title "Build $(DISPLAY_NAME)"'
	echo "$(DISPLAY_NAME) successfully stapled"

verify:
	echo "Verifying widget extension..."

	if [ ! -d "$(WIDGET_PATH)" ]; then \
		echo "ERROR: widget extension is missing at $(WIDGET_PATH)"; \
		exit 1; \
	fi

	marketingVersion=$$(/usr/libexec/PlistBuddy -c "print :objects:9A141107229E721200D29793:buildSettings:MARKETING_VERSION" "$(CURDIR)/Stats.xcodeproj/project.pbxproj") ;\
	appShort=$$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$(APP_PATH)/Contents/Info.plist") ;\
	appBuild=$$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$(APP_PATH)/Contents/Info.plist") ;\
	widgetShort=$$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$(WIDGET_PATH)/Contents/Info.plist") ;\
	widgetBuild=$$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$(WIDGET_PATH)/Contents/Info.plist") ;\
	echo "Declared: $$marketingVersion" ;\
	echo "App:    $$appShort ($$appBuild)" ;\
	echo "Widget: $$widgetShort ($$widgetBuild)" ;\
	if [ "$$appShort" != "$$marketingVersion" ]; then \
		echo "ERROR: built app version ($$appShort) does not match the declared MARKETING_VERSION ($$marketingVersion)." ;\
		exit 1; \
	fi ;\
	if [ "$$appShort" != "$$widgetShort" ] || [ "$$appBuild" != "$$widgetBuild" ]; then \
		echo "ERROR: widget extension version ($$widgetShort/$$widgetBuild) does not match app version ($$appShort/$$appBuild)." ;\
		echo "PluginKit keys widgets on bundle-id + version; a stale version makes the widget disappear from the picker after update." ;\
		exit 1; \
	fi

	codesign --verify --strict "$(WIDGET_PATH)" || { echo "ERROR: widget extension code signature is invalid"; exit 1; }

	echo "Widget extension verified successfully"

	python3 -B "$(CURDIR)/Kit/scripts/verify-team-binding.py" --app "$(APP_PATH)" --expected-team "$(DEVELOPMENT_TEAM)" || { echo "ERROR: app/helper team binding is invalid"; exit 1; }

	for f in "Contents/Resources/Licenses/LICENSE" "Contents/Resources/Licenses/LICENSE.txt" "Contents/Resources/Licenses/Snappy-LICENSE.txt"; do \
		if [ ! -f "$(APP_PATH)/$$f" ]; then \
			echo "ERROR: bundled license is missing: $$f"; \
			exit 1; \
		fi; \
	done

	echo "Bundled licenses verified successfully"

prepare-dmg:
	if [ ! -d "$(CURDIR)/create-dmg" ]; then \
	    git clone https://github.com/create-dmg/create-dmg "$(CURDIR)/create-dmg"; \
	fi

	"$(CURDIR)/create-dmg/create-dmg" \
	    --volname "$(DISPLAY_NAME)" \
	    --background "./Stats/Supporting Files/background.png" \
	    --window-pos 200 120 \
	    --window-size 500 320 \
	    --icon-size 80 \
	    --icon "$(APP).app" 125 175 \
	    --hide-extension "$(APP).app" \
	    --app-drop-link 375 175 \
	    --no-internet-enable \
	    "$(CURDIR)/$(APP).dmg" \
	    "$(APP_PATH)"

	rm -rf "$(CURDIR)/create-dmg"

prepare-dSYM:
	echo "Zipping dSYMs..."
	cd "$(BUILD_PATH)/$(APP).xcarchive/dSYMs" && zip -r "$(CURDIR)/dSYMs.zip" .
	echo "Created zip with dSYMs"

# --- HELPERS --- #

test-smc:
	python3 -B "$(CURDIR)/Kit/scripts/run-smc-tests.py"

clean:
	rm -rf "$(BUILD_PATH)"
	if [ -a "$(CURDIR)/dSYMs.zip" ]; then rm "$(CURDIR)/dSYMs.zip"; fi;
	if [ -a "$(CURDIR)/$(APP).dmg" ]; then rm "$(CURDIR)/$(APP).dmg"; fi;

next-version:
	versionNumber=$$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$(CURDIR)/Stats/Supporting Files/Info.plist") ;\
	echo "Actual version is: $$versionNumber" ;\
	versionNumber=$$((versionNumber + 1)) ;\
	echo "Next version is: $$versionNumber" ;\
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $$versionNumber" "$(CURDIR)/Stats/Supporting Files/Info.plist" ;\

check:
	@if [ -z "$(NOTARY_ID)" ]; then \
		echo "Set NOTARY_ID=<submission-id> when running make check."; \
		exit 1; \
	fi
	xcrun notarytool log "$(NOTARY_ID)" --keychain-profile "$(NOTARY_PROFILE)"

history:
	xcrun notarytool history --keychain-profile "$(NOTARY_PROFILE)"

open:
	osascript -e 'display notification "$(DISPLAY_NAME) signed and ready for distribution" with title "Build $(DISPLAY_NAME)"'
	echo "Opening working folder..."
	open "$(CURDIR)"

smc:
	$(MAKE) --directory="$(CURDIR)/smc"
	open "$(CURDIR)/smc"

leveldb:
	if [ ! -d "$(CURDIR)/leveldb-source" ]; then \
		git clone --recurse-submodules https://github.com/google/leveldb.git "$(CURDIR)/leveldb-source"; \
	fi
	mkdir -p "$(CURDIR)/leveldb-source/build"
	cd "$(CURDIR)/leveldb-source/build" && cmake -DCMAKE_OSX_ARCHITECTURES="x86_64;arm64" -DCMAKE_BUILD_TYPE=Release .. && cmake --build .
	cp "$(CURDIR)/leveldb-source/build/libleveldb.a" "$(CURDIR)/Kit/lldb/libleveldb.a"
	rm -rf "$(CURDIR)/leveldb-source"
