#!/bin/bash
# Builds Purify.app in this folder. Installs nothing and sends nothing anywhere.
# macOS ties Full Disk Access to the signature. With a signing certificate the access lasts through every new build.
# The first Developer ID or Apple Development certificate in your keychain is used, or the one named in SIGN_AS. Without any, the app gets a
# local, unnamed signature, and macOS asks again after each build.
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
<key>CFBundleShortVersionString</key><string>4.7</string>
<key>CFBundleVersion</key><string>11</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDesktopFolderUsageDescription</key><string>Purify measures the files on your Desktop to show what takes up space.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Purify measures the files in Documents to show what takes up space.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Purify measures the files in Downloads to show what takes up space.</string>
<key>NSPhotoLibraryUsageDescription</key><string>Purify compares photos taken close together to find near-identical shots. Nothing leaves this Mac.</string>
</dict></plist>
P
known=$(security find-identity -v -p codesigning 2>/dev/null || true)
sign=${SIGN_AS:-$(awk '/"Developer ID Application/{d=d?d:$2} /"Apple Development/{a=a?a:$2} END{print d?d:a}' <<< "$known")}
codesign --force --sign "${sign:--}" "$app"
[ -n "$sign" ] && echo "Signed with your certificate, so macOS keeps its permissions for later builds." || echo "Signed without a certificate, so macOS asks for Full Disk Access again after every build."
codesign --verify --strict "$app"
[ -e Purify.app ] && { [ "$(defaults read "$PWD/Purify.app/Contents/Info" CFBundleIdentifier)" = local.purify.app ] || { echo "Purify.app here is something else, so it was left alone."; exit 1; }; rm -rf Purify.app; }
mv "$app" Purify.app
echo "Built $PWD/Purify.app"
