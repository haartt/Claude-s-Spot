#!/bin/zsh
# Build test version "Claude's spot 2.2.app" into this folder (app-v2.2/). Old app stays untouched.
set -e
cd "${0:A:h}"
# SwiftUI macros (@State…) need Xcode's toolchain, not just the Command Line Tools.
[ -d /Applications/Xcode.app ] && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
BUILD="${TMPDIR:-/tmp}/claudes-spot-v22-build"   # ~1 GB compiler cache, kept out of this (portable) folder
swift build -c release --scratch-path "$BUILD"
APP="Claude's spot 2.2.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BUILD/release/ClaudesSpot" "$APP/Contents/MacOS/ClaudesSpot"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources" && cp AppIcon.icns "$APP/Contents/Resources/"   # icon; source drawing: AppIcon.svg
# SwiftPM stamps the binary with "built with SDK 14" (= minimum version). macOS then draws the OLD look
# (old window buttons, no Liquid Glass). Write the real SDK version so the system uses the current design.
SDK=$(xcrun --sdk macosx --show-sdk-version)   # --sdk macosx: plain xcrun may pick a broken default SDK path
xcrun vtool -set-build-version macos 14.0 "$SDK" -replace -output "$APP/Contents/MacOS/ClaudesSpot" "$APP/Contents/MacOS/ClaudesSpot"
codesign --force --sign - "$APP"   # ad-hoc signature: lets macOS run a locally built app
echo "Built: ${APP:A}"
