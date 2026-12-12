#!/bin/bash
# keep the build copy out of Spotlight/Launchpad so only /Applications/Waqti.app shows up
mkdir -p build && touch build/.metadata_never_index
# Builds Waqti.app into ./build without Xcode project files. Free: ad-hoc signed, no Apple developer account.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Waqt"
APP="build/Waqti.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Waqt"
# Release copies carry no build paths (they contain the folder of whoever built them): drop debug symbols/paths.
strip -S -x "$APP/Contents/MacOS/Waqt" 2>/dev/null || true
cp Resources/Info.plist "$APP/Contents/Info.plist"
# The version lives in ./VERSION only (the release tag must be v$VERSION; the in-app updater compares it).
VERSION="$(tr -d '[:space:]' < VERSION)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/NotificationIcons/*.svg "$APP/Contents/Resources/"
# Waqti's own notification sounds (synthesised by scripts/sounds/make-sounds.py).
cp Resources/Sounds/*.wav "$APP/Contents/Resources/"
# Thmanyah fonts for the Prayer screen reminder (registered at launch) and its verses/hadiths.
cp Resources/Fonts/*.otf Resources/Reminders/reminders.json "$APP/Contents/Resources/"
cp Resources/Brand/menubar.png Resources/Brand/menubar@2x.png "$APP/Contents/Resources/"
# Interface languages (Arabic source + translations). Strings are looked up in Bundle.main, i.e. here.
for L in ar en fr es; do cp -R "Resources/Localization/$L.lproj" "$APP/Contents/Resources/"; done
# The browser extension for page blocking (copied by the app to Application Support, loaded unpacked by the user).
rsync -a --exclude test browser-extension "$APP/Contents/Resources/"
# Ad-hoc signature with a fixed designated requirement (the bundle id), so macOS keeps the
# Accessibility / Automation / Calendar permissions across rebuilds and updates.
codesign --force --sign - --identifier app.waqt.mac --requirements '=designated => identifier "app.waqt.mac"' "$APP"
echo "Built $APP"
