#!/bin/zsh
# Builds build/Timelapse Studio.app. Signs with $SIGN_IDENTITY, or ad hoc for this Mac only.
set -e
cd "${0:A:h}/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build -c release --product TimelapseStudio
APP="build/Timelapse Studio.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/TimelapseStudio" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
swift scripts/make-icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"; rm -rf build/AppIcon.iconset
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP"
