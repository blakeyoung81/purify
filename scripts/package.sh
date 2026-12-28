#!/bin/bash
# Builds Purify.app in this folder. Installs nothing and sends nothing anywhere.
# Set SIGN_AS to a signing identity to keep macOS permissions across rebuilds; the default is a local, unnamed signature.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Purify
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
swiftc -parse-as-library Sources/Purify/Logo.swift scripts/make-icon.swift -o "$tmp/make-icon"
"$tmp/make-icon" "$tmp/Purify.iconset"
app="$tmp/Purify.app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconutil -c icns "$tmp/Purify.iconset" -o "$app/Contents/Resources/Purify.icns"
cp .build/release/Purify "$app/Contents/MacOS/Purify"
strip -x "$app/Contents/MacOS/Purify"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.purify.app</string>
<key>CFBundleName</key><string>Purify</string>
<key>CFBundleExecutable</key><string>Purify</string>
<key>CFBundleIconFile</key><string>Purify</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>4.2</string>
<key>CFBundleVersion</key><string>6</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDesktopFolderUsageDescription</key><string>Purify measures the files on your Desktop to show what takes up space.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Purify measures the files in Documents to show what takes up space.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Purify measures the files in Downloads to show what takes up space.</string>
<key>NSPhotoLibraryUsageDescription</key><string>Purify compares photos taken close together to find near-identical shots. Nothing leaves this Mac.</string>
</dict></plist>
P
codesign --force --sign "${SIGN_AS:--}" "$app"
codesign --verify --strict "$app"
[ -e Purify.app ] && { [ "$(defaults read "$PWD/Purify.app/Contents/Info" CFBundleIdentifier)" = local.purify.app ] || { echo "Purify.app here is something else, so it was left alone."; exit 1; }; rm -rf Purify.app; }
mv "$app" Purify.app
echo "Built $PWD/Purify.app"
