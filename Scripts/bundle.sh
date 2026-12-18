#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
    "") app=.build/Imaglo.app ;;
    --preview) app=".build/Imaglo Preview.app" ;;
    *) printf 'Usage: sh Scripts/bundle.sh [--preview]\n' >&2; exit 2 ;;
esac
swift build -c release
bin=$(swift build -c release --show-bin-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Imaglo" "$app/Contents/MacOS/"
cp Sources/Imaglo/Tuna.icns "$app/Contents/Resources/"
cp Scripts/Info.plist "$app/Contents/"
if [ "${1:-}" = "--preview" ]; then
    plutil -replace CFBundleIdentifier -string local.imaglo.viewer.preview "$app/Contents/Info.plist"
    plutil -replace CFBundleName -string "Imaglo Preview" "$app/Contents/Info.plist"
fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
