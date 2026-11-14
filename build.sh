#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
build_dir="${1:-.build}"
mkdir -p "$build_dir"
build_dir="$(cd "$build_dir" && pwd -P)"

xcodebuild -project AirRepsEQ.xcodeproj -scheme AirRepsEQ \
    -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$build_dir/DerivedData" \
    CONFIGURATION_BUILD_DIR="$build_dir" build
printf '%s\n' "$build_dir/AirReps EQ.app"
