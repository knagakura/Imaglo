#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release
bin=$(swift build -c release --show-bin-path)
app=.build/Imaglo.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Imaglo" "$app/Contents/MacOS/"
cp Sources/Imaglo/Tuna.icns "$app/Contents/Resources/"
cp Scripts/Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
