#!/usr/bin/env bash
# Builds JustPrint-unsigned.ipa and checks it. Needs a Mac with Xcode and Flutter, and no Apple account or key.
# GitHub runs this for releases. When GitHub has no free Mac, run it on your own from the release's tag.
# Usage: tool/build_ios.sh [build number]   (run from the repository's folder)
set -euo pipefail
flutter pub get
flutter build ios --release --no-codesign ${1:+--build-number "$1"}
rm -rf Payload JustPrint-unsigned.ipa
mkdir Payload
cp -R build/ios/iphoneos/Runner.app Payload/
zip -qry JustPrint-unsigned.ipa Payload
ls -l JustPrint-unsigned.ipa
plutil -p Payload/Runner.app/ro.lproj/InfoPlist.strings | grep -q "Just Print caută"
plutil -extract NSBonjourServices json -o - Payload/Runner.app/Info.plist
test "$(plutil -extract CFBundleIdentifier raw Payload/Runner.app/Info.plist)" = io.github.qsharpy.justPrint
rm -rf Payload
