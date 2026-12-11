#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/../.."
output="${1:-/tmp/bookengine-refactor/Simulator}"
app="$output/BookEngineVerify.app"
mkdir -p "$app/Shaders" "$output/ModuleCache"
cp Sources/BookEngine/Shaders/Book.metal "$app/Shaders/"
cat > "$output/StandaloneBundle.swift" <<'SWIFT'
import Foundation
extension Bundle { static let module = Bundle.main }
SWIFT
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.photoall.bookengine.verify</string>
<key>CFBundleName</key><string>BookEngine Verify</string>
<key>CFBundleDisplayName</key><string>BookEngine Verify</string>
<key>CFBundleExecutable</key><string>BookEngineVerify</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>17.0</string>
<key>LSRequiresIPhoneOS</key><true/>
<key>UIFileSharingEnabled</key><true/>
<key>LSSupportsOpeningDocumentsInPlace</key><true/>
<key>UIApplicationSupportsIndirectInputEvents</key><true/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UILaunchScreen</key><dict/>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
</dict></plist>
PLIST
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
CLANG_MODULE_CACHE_PATH="$output/ModuleCache" xcrun --sdk iphonesimulator swiftc -O -target arm64-apple-ios17.0-simulator \
    -sdk "$sdk" -module-cache-path "$output/ModuleCache" -module-name BookEngineVerify \
    Sources/BookEngine/*.swift Tools/Verification/*.swift "$output/StandaloneBundle.swift" -o "$app/BookEngineVerify"
codesign --force --sign - "$app"
print -r -- "$app"
