#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
build_dir="${1:-.build}"
app="$build_dir/AirReps EQ.app"

swift build --configuration release --scratch-path "$build_dir/swift"
binary="$(swift build --configuration release --scratch-path "$build_dir/swift" --show-bin-path)/AirRepsEQ"
mkdir -p "$app/Contents/MacOS"
cp "$binary" "$app/Contents/MacOS/AirRepsEQ"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
printf '%s\n' "$app"
