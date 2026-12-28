#!/bin/bash
# Builds GeoTag.app into ~/Applications (or the folder given). Needs only the Command Line Tools.
set -e; cd "$(dirname "$0")"; OUT=${1:-$HOME/Applications}; A="$OUT/GeoTag.app"
B="${GEOTAG_BUILD:-$PWD/.build}"
swift build -c release --product GeoTagApp --scratch-path "$B"; swift build -c release --product geotag --scratch-path "$B"
T=$(mktemp -d); mkdir -p "$T/GeoTag.app/Contents/MacOS" "$T/GeoTag.app/Contents/Resources" "$OUT"
cp "$B/release/GeoTagApp" "$T/GeoTag.app/Contents/MacOS/GeoTag"; cp Info.plist "$T/GeoTag.app/Contents/"; cp AppIcon.icns "$T/GeoTag.app/Contents/Resources/"
codesign --force --sign - "$T/GeoTag.app"; codesign --verify --strict "$T/GeoTag.app"
rm -rf "$A"; mv "$T/GeoTag.app" "$A"; echo "Built $A"
