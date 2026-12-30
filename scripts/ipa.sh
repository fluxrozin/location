#!/usr/bin/env bash
set -euo pipefail
[[ ! -e ios && ! -e build ]] || { echo '生成先に既存ファイルがあります。新しい作業コピーを使用してください。'; exit 1; }
test -s modules/location-session/ios/IDevice.xcframework/ios-arm64/Headers/idevice.h || bash scripts/idevice.sh
xcodebuild -version
npx expo prebuild --platform ios --no-install
(cd ios && pod _1.16.2_ install)
grep -q LocationSession ios/Podfile.lock
workspace=ios/Location.xcworkspace
test -d "$workspace"
xcodebuild -workspace "$workspace" -list -json > ios/schemes.json
node -e "if(!require('./ios/schemes.json').workspace.schemes.includes('Location')) process.exit(1)"
xcodebuild -workspace "$workspace" -scheme Location -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO build

cd build
mkdir Payload
app=Payload/Location.app
ditto DerivedData/Build/Products/Release-iphoneos/Location.app "$app"
cp ../third_party/IDevice-Licenses.txt "$app/"
plutil -lint "$app/Info.plist"
[[ $(plutil -extract CFBundleShortVersionString raw "$app/Info.plist") = "$(node -p "require('../app.json').expo.version")" ]]
[[ $(plutil -extract CFBundleVersion raw "$app/Info.plist") = "$(node -p "require('../app.json').expo.ios.buildNumber")" ]]
[[ -n "$(plutil -extract NSLocationWhenInUseUsageDescription raw "$app/Info.plist")" ]]
[[ -n "$(plutil -extract NSMotionUsageDescription raw "$app/Info.plist")" ]]
[[ $(plutil -extract UIFileSharingEnabled raw "$app/Info.plist") = true ]]
[[ $(plutil -extract CFBundleIdentifier raw "$app/Info.plist") = jp.rozin.location ]]
exe="$app/$(plutil -extract CFBundleExecutable raw "$app/Info.plist")"
test -x "$exe"
lipo "$exe" -verify_arch arm64
test -s "$app/main.jsbundle"
[[ $(plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName raw "$app/Info.plist") = AppIcon ]]
test -s "$app/Assets.car"
test -s "$app/AppIcon60x60@2x.png"
check_links() {
  otool -L "$1" > links.txt
  while read -r lib _; do
    case "$lib" in
      @rpath/*.framework/*) test -s "$app/Frameworks/${lib#@rpath/}" ;;
    esac
  done < links.txt
}
check_links "$exe"
for framework in "$app"/Frameworks/*.framework; do
  [[ -d "$framework" ]] || continue
  binary="$framework/$(plutil -extract CFBundleExecutable raw "$framework/Info.plist")"
  lipo "$binary" -verify_arch arm64
  check_links "$binary"
done
ditto -c -k --keepParent --norsrc Payload Location.ipa
unzip -tq Location.ipa
unzip -Z1 Location.ipa > contents.txt
grep -Fx "$exe" contents.txt
grep -Fx "$app/main.jsbundle" contents.txt
