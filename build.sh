#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
build_dir="${1:-.build}"
app="$build_dir/AirReps EQ.app"
minimum_os="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"

mkdir -p "$app/Contents/MacOS"
# Pass the SDK explicitly so the Mach-O records the linked SDK as well as the minimum OS.
xcrun --sdk macosx swiftc -O -swift-version 6 -target "arm64-apple-macos$minimum_os" \
    -sdk "$sdk" Sources/AirRepsEQ/*.swift -o "$app/Contents/MacOS/AirRepsEQ"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
printf '%s\n' "$app"
