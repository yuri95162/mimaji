set -euo pipefail
src="$(pwd)"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
cp ./*.swift Info.plist "$stage/"
cd "$stage"
app=Payload/Mimaji.app
mkdir -p "$app"
cp "$src/../Android/native/src/main/assets/marks.json" "$src/../public/lobe-license.txt" "$src/../public/lucide-license.txt" "$app/"
cp Info.plist "$app/"
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
build=$(plutil -extract CFBundleVersion raw -o - Info.plist)

icons=Resources.xcassets/AppIcon.appiconset
mkdir -p "$icons"
swift Icon.swift "$icons"
echo '{"info":{"author":"xcode","version":1},"images":[{"filename":"AppIcon.png","idiom":"universal","platform":"ios","size":"1024x1024"}]}' > "$icons/Contents.json"
xcrun actool Resources.xcassets --compile "$app" --platform iphoneos --minimum-deployment-target 16.0 --app-icon AppIcon --target-device iphone --target-device ipad --output-partial-info-plist icons.plist
/usr/libexec/PlistBuddy -c "Merge icons.plist" "$app/Info.plist"
test -s "$app/Assets.car"
plutil -extract CFBundleIcons xml1 -o - "$app/Info.plist"
xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios16.0 Vault.swift OTP.swift Native.swift Mimaji.swift -o "$app/Mimaji"
zip -qr Mimaji-iOS-${version}-unsigned.ipa Payload

# The standard IPA remains usable with signers without App Groups.
ext="$app/PlugIns/Passwords.appex"
mkdir -p "$ext"
cat > "$ext/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>cn.mimaji.personal.Passwords</string>
<key>CFBundleDisplayName</key><string>密码集</string>
<key>CFBundleName</key><string>Passwords</string>
<key>CFBundleExecutable</key><string>Passwords</string>
<key>CFBundleVersion</key><string>$build</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>MinimumOSVersion</key><string>16.0</string>
<key>NSExtension</key><dict>
<key>NSExtensionPointIdentifier</key><string>com.apple.authentication-services-credential-provider-ui</string>
<key>NSExtensionPrincipalClass</key><string>PasswordProvider</string>
</dict></dict></plist>
PLIST
sed '/^struct Snapshot:/,$d' Vault.swift > ProviderBox.swift
xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -application-extension -O -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios16.0 ProviderBox.swift Provider.swift -Xlinker -e -Xlinker _NSExtensionMain -o "$ext/Passwords"
plutil -lint "$ext/Info.plist"
zip -qr Mimaji-iOS-${version}-AutoFill-unsigned.ipa Payload

mv Mimaji-iOS-${version}-*.ipa "$src/"
