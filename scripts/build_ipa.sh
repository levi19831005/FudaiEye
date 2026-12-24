#!/usr/bin/env bash
# macOS 本地构建未签名 IPA（需要 Xcode + xcodegen: brew install xcodegen）
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate

xcodebuild \
  -project FudaiEye.xcodeproj \
  -scheme FudaiEye \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build

APP="build/Build/Products/Release-iphoneos/FudaiEye.app"
test -d "$APP"

rm -rf Payload FudaiEye-unsigned.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qry FudaiEye-unsigned.ipa Payload
rm -rf Payload
ls -lh FudaiEye-unsigned.ipa
