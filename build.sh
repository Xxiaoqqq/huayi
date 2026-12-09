#!/bin/bash
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)"
destination="${1:-$source_dir/Build}"
cache_dir="${2:-$source_dir/.module-cache}"
app="$destination/划译.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$cache_dir"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
architecture="$(uname -m)"
xcrun swiftc -sdk "$sdk" -target "$architecture-apple-macosx26.0" \
    -module-cache-path "$cache_dir" -parse-as-library -O -whole-module-optimization \
    "$source_dir"/Sources/*.swift -o "$app/Contents/MacOS/Inkling"
cp "$source_dir/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$source_dir/Resources/Britfone.csv" "$source_dir/Resources/Britfone-LICENSE.txt" \
   "$source_dir/Resources/cinnamon.png" "$source_dir/Resources/egg.png" "$app/Contents/Resources/"
sips -z 512 512 "$source_dir/Resources/cinnamon.png" --out "$cache_dir/Inkling-icon.png" >/dev/null
sips -s format icns "$cache_dir/Inkling-icon.png" --out "$app/Contents/Resources/Inkling.icns" >/dev/null
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
