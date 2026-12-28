#!/bin/bash
# Builds Tidemark.app in this folder. Installs nothing and sends nothing anywhere.
# Set SIGN_AS to a signing identity to keep macOS permissions across rebuilds; the default is a local, unnamed signature.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Tidemark
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
swiftc -parse-as-library Sources/Tidemark/Logo.swift scripts/make-icon.swift -o "$tmp/make-icon"
"$tmp/make-icon" "$tmp/Tidemark.iconset"
app="$tmp/Tidemark.app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconutil -c icns "$tmp/Tidemark.iconset" -o "$app/Contents/Resources/Tidemark.icns"
cp .build/release/Tidemark "$app/Contents/MacOS/Tidemark"
strip -x "$app/Contents/MacOS/Tidemark"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tidemark.app</string>
<key>CFBundleName</key><string>Tidemark</string>
<key>CFBundleExecutable</key><string>Tidemark</string>
<key>CFBundleIconFile</key><string>Tidemark</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDesktopFolderUsageDescription</key><string>Tidemark measures the files on your Desktop to show what takes up space.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Tidemark measures the files in Documents to show what takes up space.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Tidemark measures the files in Downloads to show what takes up space.</string>
<key>NSPhotoLibraryUsageDescription</key><string>Tidemark compares photos taken close together to find near-identical shots. Nothing leaves this Mac.</string>
</dict></plist>
P
codesign --force --sign "${SIGN_AS:--}" "$app"
codesign --verify --strict "$app"
[ -e Tidemark.app ] && { [ "$(defaults read "$PWD/Tidemark.app/Contents/Info" CFBundleIdentifier)" = local.tidemark.app ] || { echo "Tidemark.app here is something else, so it was left alone."; exit 1; }; rm -rf Tidemark.app; }
mv "$app" Tidemark.app
echo "Built $PWD/Tidemark.app"
