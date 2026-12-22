#!/bin/bash
# Builds dist/MurMur Flow.app. Needs Xcode 26 or its Command Line Tools.
#
#   scripts/build-app.sh             for this Mac
#   scripts/build-app.sh universal   for Apple silicon and Intel
#
# SIGN_IDENTITY="Developer ID Application: ..." signs for distribution. Without it the app is signed
# ad hoc, which is fine on your own Mac, but macOS will ask for Accessibility again after each rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

flags=(-c release)
[[ "${1:-}" == universal ]] && flags+=(--arch arm64 --arch x86_64)

swift build "${flags[@]}" --product MurMurFlow
products="$(swift build "${flags[@]}" --show-bin-path)"

app="dist/MurMur Flow.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$products/MurMurFlow" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns Resources/sample.wav "$app/Contents/Resources/"

framework="$products/whisper.framework"
if [[ ! -d "$framework" ]]; then
    framework="$(find .build/artifacts -type d -path '*macos*' -name whisper.framework | head -1)"
fi
ditto "$framework" "$app/Contents/Frameworks/whisper.framework"
if lipo "$app/Contents/MacOS/MurMurFlow" -verify_arch x86_64; then
    scripts/speed-up-intel.sh "$app/Contents/Frameworks/whisper.framework"
fi

identity="${SIGN_IDENTITY:--}"
options=()
[[ "$identity" != "-" ]] && options=(--options runtime --timestamp)
codesign --force --sign "$identity" ${options[@]+"${options[@]}"} "$app/Contents/Frameworks/whisper.framework"
codesign --force --sign "$identity" ${options[@]+"${options[@]}"} --entitlements Resources/App.entitlements "$app"
codesign --verify --strict "$app"
echo "Built $app"
