#!/usr/bin/env bash
# Build libytspeed.dylib (arm64, iOS >= 15.0). Cần macOS + Xcode (iOS SDK).
set -euo pipefail
cd "$(dirname "$0")"

OUT=build
mkdir -p "$OUT"

xcrun --sdk iphoneos clang \
  -arch arm64 -miphoneos-version-min=15.0 \
  -fobjc-arc -O2 -Wall -Wextra \
  -dynamiclib -install_name @executable_path/libytspeed.dylib \
  -framework Foundation -framework UIKit -framework WebKit \
  ytspeed.m -o "$OUT/libytspeed.dylib"

# Chữ ký ad-hoc; ESign/Sideloadly sẽ ký lại khi đóng gói IPA.
codesign -f -s - "$OUT/libytspeed.dylib"

file "$OUT/libytspeed.dylib"
