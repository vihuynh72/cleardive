#!/bin/sh
# Builds "build/Clear Dive.app" and signs it. "./build.sh install" also puts it in
# Applications and opens it. Apple silicon only.
set -eu
cd "$(dirname "$0")"

APP="build/Clear Dive.app"
swift build -c release --arch arm64 --product ClearDive
BIN="$(swift build -c release --arch arm64 --show-bin-path)/ClearDive"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ClearDive"
cp -R Fonts Sources/ClearDive/TurnJudge.mlmodelc "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>ATSApplicationFontsPath</key>
	<string>Fonts</string>
	<key>CFBundleExecutable</key>
	<string>ClearDive</string>
	<key>CFBundleIdentifier</key>
	<string>app.cleardive.ClearDive</string>
	<key>CFBundleName</key>
	<string>Clear Dive</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1.0</string>
	<key>CFBundleVersion</key>
	<string>0.1.0</string>
	<key>LSMinimumSystemVersion</key>
	<string>26.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSDesktopFolderUsageDescription</key>
	<string>To open and read your files there when you ask for them.</string>
	<key>NSDocumentsFolderUsageDescription</key>
	<string>To open and read your files there when you ask for them.</string>
	<key>NSDownloadsFolderUsageDescription</key>
	<string>To open and read your files there when you ask for them.</string>
	<key>NSFileProviderDomainUsageDescription</key>
	<string>To open and read your files there when you ask for them.</string>
	<key>NSMicrophoneUsageDescription</key>
	<string>Clear Dive listens for your commands. Speech is turned into text on this Mac.</string>
	<key>NSRemindersFullAccessUsageDescription</key>
	<string>To put something on your list when you say “remind me”.</string>
</dict>
</plist>
PLIST
# The icon in its light, dark and tinted form, and the keys that name it. The paths are whole, because
# actool answers from a process that may have been started in another folder.
xcrun actool "$PWD/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --app-icon AppIcon \
	--platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist "$PWD/build/icon.plist" \
	--errors --warnings --output-format human-readable-text
/usr/libexec/PlistBuddy -c "Merge build/icon.plist" "$APP/Contents/Info.plist"

# While a job goes on, this opens the app again after a crash or a restart, see Power.swift.
mkdir -p "$APP/Contents/Library/LaunchAgents"
cat > "$APP/Contents/Library/LaunchAgents/app.cleardive.keeper.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>app.cleardive.keeper</string>
	<key>BundleProgram</key>
	<string>Contents/MacOS/ClearDive</string>
	<key>ProgramArguments</key>
	<array>
		<string>ClearDive</string>
		<string>--reopen</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>QueueDirectories</key>
	<array>
		<string>/private/tmp/app.cleardive.jobs</string>
	</array>
	<key>ThrottleInterval</key>
	<integer>60</integer>
</dict>
</plist>
PLIST

# macOS ties the permissions you give to the signature. An ad hoc signature is new
# with every build and loses them, so use the Apple Development identity if there is one.
IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)"
codesign --force --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
if [ -n "$IDENTITY" ]; then
	echo "Built $APP, signed with your Apple Development identity"
else
	echo "Built $APP, signed ad hoc: macOS will ask for permissions again after each build"
fi

if [ "${1:-}" = install ]; then
	pkill -x ClearDive || true
	rm -rf "/Applications/Clear Dive.app"
	cp -R "$APP" /Applications/
	open "/Applications/Clear Dive.app"
fi
