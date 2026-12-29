#!/bin/bash
# Builds the App Store edition into build/store/Purify Mac Cleaner.app: sandboxed, for Apple and Intel Macs. Sends nothing anywhere.
# With --test it gets a local signature and may read this home folder without the folder window, for trying it out. Never upload that one.
set -euo pipefail
cd "$(dirname "$0")/.."
id=${STORE_ID:-com.ivytutoring.purify}; version=${STORE_VERSION:-1.0}; build=${STORE_BUILD:-2}
export PURIFY_STORE=1
flags=(-c release --product Purify --scratch-path build/store/scratch --arch arm64 --arch x86_64)
swift build "${flags[@]}"
bin=$(swift build "${flags[@]}" --show-bin-path)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
swiftc -parse-as-library Sources/Purify/Logo.swift scripts/make-icon.swift -o "$tmp/make-icon"; "$tmp/make-icon" "$tmp/Purify.iconset"
app="build/store/Purify Mac Cleaner.app"  # its own file name, so it never replaces the download edition
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconutil -c icns "$tmp/Purify.iconset" -o "$app/Contents/Resources/Purify.icns"
cp "$bin/Purify" "$app/Contents/MacOS/Purify"; strip -x "$app/Contents/MacOS/Purify"
sdk=$(xcrun --sdk macosx --show-sdk-version); xcode=$(xcodebuild -version)
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>Purify</string>
<key>CFBundleDisplayName</key><string>Purify</string>
<key>CFBundleExecutable</key><string>Purify</string>
<key>CFBundleIconFile</key><string>Purify</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>ITSAppUsesNonExemptEncryption</key><false/>
<key>DTPlatformName</key><string>macosx</string>
<key>DTPlatformVersion</key><string>$sdk</string>
<key>DTSDKName</key><string>macosx$sdk</string>
<key>DTXcode</key><string>$(awk '/^Xcode/{split($2,v,"."); printf "%02d%d%d", v[1], v[2], v[3]}' <<< "$xcode")</string>
<key>DTXcodeBuild</key><string>$(awk '/^Build/{print $3}' <<< "$xcode")</string>
<key>NSDesktopFolderUsageDescription</key><string>Purify measures the files on your Desktop to show what takes up space.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Purify measures the files in Documents to show what takes up space.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Purify measures the files in Downloads to show what takes up space.</string>
<key>NSPhotoLibraryUsageDescription</key><string>Purify compares photos taken close together to find near-identical shots. Nothing leaves this Mac.</string>
</dict></plist>
P
cp scripts/store/PrivacyInfo.xcprivacy "$app/Contents/Resources/"
rights=scripts/store/Purify.entitlements
if [ "${1:-}" = --test ]; then
  rights="$tmp/test.entitlements"; cp scripts/store/Purify.entitlements "$rights"
  /usr/libexec/PlistBuddy -c "Add :com.apple.security.temporary-exception.files.home-relative-path.read-write array" -c "Add :com.apple.security.temporary-exception.files.home-relative-path.read-write:0 string /" "$rights"
fi
codesign --force --sign - --entitlements "$rights" "$app"
codesign --verify --strict "$app"; echo "Built $PWD/$app ($(lipo -archs "$app/Contents/MacOS/Purify"))"
