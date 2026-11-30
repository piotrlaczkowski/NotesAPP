.PHONY: help project build build-ios build-mac test install-mac run-mac export-mac archive-mac export-ios clean

DERIVED = build/xcode
PROJECT = -project NotesApp.xcodeproj -derivedDataPath "$(DERIVED)"
MAC_APP = $(DERIVED)/Build/Products/Release/NotesAppMac.app

help:
	@echo "make test | build | install-mac | run-mac | export-mac | archive-mac | export-ios"

project:
	xcodegen generate

test:
	swift test
	python3 -m unittest discover -s scripts -p 'test_*.py'

build: build-ios build-mac

build-ios: project
	xcodebuild $(PROJECT) -scheme NotesApp -configuration Release -destination 'generic/platform=iOS Simulator' build

build-mac: project
	xcodebuild $(PROJECT) -scheme NotesAppMac -configuration Release -destination 'platform=macOS' build

install-mac: build-mac
	python3 scripts/install_mac.py "$(MAC_APP)"

run-mac: install-mac
	open /Applications/NotesAppMac.app

export-mac: build-mac
	ditto -ck --keepParent "$(MAC_APP)" build/NotesAppMac.zip

archive-mac: project
	xcodebuild $(PROJECT) -scheme NotesAppMac -configuration Release -archivePath build/NotesAppMac.xcarchive archive

export-ios: project
	xcodebuild $(PROJECT) -scheme NotesApp -configuration Release -destination 'generic/platform=iOS' -archivePath build/NotesApp.xcarchive archive

clean:
	xcodebuild $(PROJECT) -scheme NotesAppMac clean
	xcodebuild $(PROJECT) -scheme NotesApp clean
