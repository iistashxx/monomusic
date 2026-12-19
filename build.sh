#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != "Darwin" ]] || ! command -v xcodebuild >/dev/null; then
    echo "Use a Mac with Xcode 26+ or the included GitHub Actions workflow." >&2
    exit 1
fi
xcodebuild -version
SDK="$(xcrun --sdk iphoneos --show-sdk-version)"
if [[ "${SDK%%.*}" -lt 26 ]]; then
    echo "MONO requires the iOS 26 SDK or newer." >&2
    exit 1
fi
plutil -lint MONO/Info.plist MONO/PrivacyInfo.xcprivacy MONO.xcodeproj/project.pbxproj
OUT="$PWD/build"
mkdir -p "$OUT"
WORK="$(mktemp -d "$OUT/Package.XXXXXXXX")"
xcodebuild -project MONO.xcodeproj -scheme MONO -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$OUT/DerivedData" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    ONLY_ACTIVE_ARCH=NO build
APP="$OUT/DerivedData/Build/Products/Release-iphoneos/MONO.app"
test -f "$APP/MONO"
test -f "$APP/Assets.car"
test -f "$APP/PrivacyInfo.xcprivacy"
xcrun lipo -verify_arch arm64 "$APP/MONO"
mkdir -p "$WORK/Payload"
ditto "$APP" "$WORK/Payload/MONO.app"
(cd "$WORK" && /usr/bin/zip -qry "MONO.ipa" Payload)
unzip -tq "$WORK/MONO.ipa"
mv "$WORK/MONO.ipa" "$OUT/MONO.ipa"
echo "Unsigned IPA ready: $OUT/MONO.ipa"
