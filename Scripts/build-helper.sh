#!/usr/bin/env bash
# Builds the helper library that Duoize puts inside older apps.   build-helper.sh [iphoneos|iphonesimulator] [output]
# It is stored as .bin, so nothing treats it as a part of Duoize itself.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK="${1:-iphoneos}"; OUT="${2:-Duoize/Resources/DuoHelper.bin}"
[ "$SDK" = iphoneos ] && TARGET=arm64-apple-ios15.0 || TARGET=arm64-apple-ios15.0-simulator
xcrun --sdk "$SDK" clang -target "$TARGET" -isysroot "$(xcrun --sdk "$SDK" --show-sdk-path)" \
  -dynamiclib -fobjc-arc -fmodules -Os -Wall -Werror -Wno-deprecated-declarations -Wno-deprecated-implementations -Wno-unguarded-availability-new \
  -install_name @executable_path/Frameworks/DuoHelper.dylib -framework UIKit -framework Foundation \
  Helper/DuoHelper.m -o "$OUT"
ls -l "$OUT"
