#!/bin/bash
# Builds Wingman for a stock iPhone on a Mac build machine (GitHub's macOS runner):
#   out/Wingman-<version>.ipa   for the phone, not yet signed with an Apple ID (Sideloadly / AltStore do that)
#   out/sim/Wingman.app         for the iOS Simulator (stock/selftest.sh runs it)
set -euo pipefail
cd "$(dirname "$0")"

VER=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)".*/\1/p' project.yml | head -1)
HVER=$(sed -n 's/^#define WA_VERSION @"\(.*\)".*/\1/p' Shared/WAShared.h | head -1)
echo "version: project.yml $VER, WAShared.h $HVER"
[ "$VER" = "$HVER" ] || { echo "the two version numbers differ"; exit 1; }

command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
xcodegen generate
rm -rf build out
mkdir -p out

echo "=== iPhone build ==="
set -o pipefail
xcodebuild -project Wingman.xcodeproj -target Wingman -configuration Release -sdk iphoneos \
  SYMROOT="$PWD/build/phone" OBJROOT="$PWD/build/phone-obj" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS="" \
  build 2>&1 | tee out/phone-build.log | grep -E "error|warning: unused|BUILD|\*\*" || true
grep -q "BUILD SUCCEEDED" out/phone-build.log || { echo "iPhone build failed:"; grep -n -B2 -A12 "error" out/phone-build.log | head -150; exit 1; }

APP="build/phone/Release-iphoneos/Wingman.app"
test -d "$APP/PlugIns/WingmanKeyboard.appex" || { echo "the keyboard is not inside the app"; exit 1; }
test -d "$APP/PlugIns/WingmanBroadcast.appex" || { echo "the screen broadcast is not inside the app"; exit 1; }
test ! -e "$APP/sample-chat.png" || echo "NOTE: the self-test's sample chat is still in the phone app"
lipo -info "$APP/Wingman" "$APP/PlugIns/WingmanKeyboard.appex/WingmanKeyboard"
echo "built with SDK $(/usr/libexec/PlistBuddy -c 'Print :DTSDKName' "$APP/Info.plist"), runs on iOS $(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$APP/Info.plist") and later"

# The phone needs no symbol names: they go to out/dsym (for reading a crash report), the binaries are stripped.
mkdir -p out/dsym
cp -R build/phone/Release-iphoneos/*.dSYM out/dsym/ 2>/dev/null || echo "no .dSYM made"
for BIN in "$APP/Wingman" "$APP/PlugIns/WingmanKeyboard.appex/WingmanKeyboard" "$APP/PlugIns/WingmanBroadcast.appex/WingmanBroadcast"; do
  BEFORE=$(stat -f %z "$BIN")
  xcrun strip -x -S "$BIN"
  echo "stripped $(basename "$BIN"): $BEFORE -> $(stat -f %z "$BIN") bytes"
done

# An ad hoc signature that carries the entitlements, so the tool that signs it for the phone sees the App Group.
codesign -f -s - --entitlements gen/WingmanKeyboard.entitlements "$APP/PlugIns/WingmanKeyboard.appex"
codesign -f -s - --entitlements gen/WingmanBroadcast.entitlements "$APP/PlugIns/WingmanBroadcast.appex"
codesign -f -s - --entitlements gen/Wingman.entitlements "$APP"
codesign -d --entitlements - "$APP" 2>&1 | grep -c "application-groups" || true
codesign --verify --deep --strict "$APP" && echo "ad hoc signature is whole" || echo "WARNING: the ad hoc signature did not verify"

rm -rf build/ipa && mkdir -p build/ipa/Payload
cp -R "$APP" build/ipa/Payload/
(cd build/ipa && zip -qry "../../out/Wingman-$VER.ipa" Payload)
ls -la out/*.ipa

echo "=== Simulator build (Release too: the self-test runs the code as it is optimised for the phone) ==="
xcodebuild -project Wingman.xcodeproj -target Wingman -configuration Release -sdk iphonesimulator \
  SYMROOT="$PWD/build/sim" OBJROOT="$PWD/build/sim-obj" \
  ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER="" \
  build 2>&1 | tee out/sim-build.log | grep -E "error|BUILD|\*\*" || true
grep -q "BUILD SUCCEEDED" out/sim-build.log || { echo "Simulator build failed:"; grep -n -B2 -A12 "error" out/sim-build.log | head -150; exit 1; }
mkdir -p out/sim && cp -R build/sim/Release-iphonesimulator/Wingman.app out/sim/
test -f out/sim/Wingman.app/sample-chat.png || { echo "the sample chat is missing from the Simulator app"; exit 1; }
echo "built Wingman $VER"
