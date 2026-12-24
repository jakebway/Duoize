#!/usr/bin/env bash
# Builds an UNSIGNED Duoize.ipa (FlareStore or any sideloader signs it when you install).
set -uo pipefail
cd "$(dirname "$0")/.."
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
LOG=build-ipa.log

echo "::group::Build"
{
  bash Scripts/build-helper.sh &&
  rm -rf Duoize.xcodeproj &&
  xcodegen generate &&
  xcodebuild -project Duoize.xcodeproj -scheme Duoize -configuration Release -sdk iphoneos \
    -destination 'generic/platform=iOS' -derivedDataPath build \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    COMPILER_INDEX_STORE_ENABLE=NO DEBUG_INFORMATION_FORMAT=dwarf build
} 2>&1 | tee "$LOG"
STATUS=${PIPESTATUS[0]}
echo "::endgroup::"
if [ "$STATUS" -ne 0 ]; then
  { echo "## Build failed"; echo "Copy the lines below and paste them to Claude:"; echo '```'; grep -E "error:|fatal error" "$LOG" | sort -u | head -40; echo '```'; } >> "$SUMMARY"
  exit 1
fi

APP="$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' | head -1)"
[ -f "$APP/DuoHelper.bin" ] || { echo "The helper library is missing from the app" >&2; exit 1; }
rm -rf Payload Duoize.ipa
mkdir Payload && cp -R "$APP" Payload/ && APP="Payload/$(basename "$APP")"

# The iPhone Duo gives the whole screen only to apps built with SDK 27.1 or later. If this Mac has an older one, say 27.1 (Duoize's own trick).
BIN="$APP/Duoize"; PL="$APP/Info.plist"
SDK=$(xcrun vtool -show-build "$BIN" | awk '/ sdk/{print $2; exit}')
if [ "$(printf '%s\n27.1\n' "$SDK" | sort -V | head -1)" != 27.1 ]; then
  xcrun vtool -set-build-version ios 17.0 27.1 -replace -output "$BIN.new" "$BIN" && mv "$BIN.new" "$BIN" && chmod +x "$BIN" || exit 1
  /usr/libexec/PlistBuddy -c "Set :DTPlatformVersion 27.1" -c "Set :DTSDKName iphoneos27.1" "$PL" || exit 1
fi
xcrun vtool -show-build "$BIN" | grep -E "platform|minos|sdk"
[ -n "${BUILD_NUMBER:-}" ] && /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PL"

zip -qry Duoize.ipa Payload
ls -lh Duoize.ipa
