#!/usr/bin/env bash
# Feature: ci
# The Mac files of a release, the same on GitHub's Mac (release.yml) and on our
# own (tool/mac_release.py): the app, its debug symbols and the command line.
#
#   tool/mac_build.sh FOLDER
set -euo pipefail
mkdir -p "$1"
out=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."

# Android and iOS are built by jobs of their own.
ANTHORUM_SKIP_ANDROID=1 ANTHORUM_SKIP_IOS=1 ./tool/setup_typst_native.sh
./tool/assert_source_built.sh macos
# typst_flutter's Package.swift links the .a via a relative -Xlinker path that
# xcodebuild resolves against the repo parent on CI runners (locally it resolves
# against the package dir). Mirror the prebuilt dir there so both find it.
rm -rf ../.typst_flutter_prebuilt
cp -R packages/typst_flutter/.typst_flutter_prebuilt ../.typst_flutter_prebuilt
# Flutter >= 3.44.8 turns on Swift Package Manager integration, which skips
# CocoaPods plugin embedding with this repo's non-standard Podfile and shipped
# v0.1.0+87 with NO plugin frameworks (Typst engine, file picker, share,
# notifications all missing). Force CocoaPods until the project is migrated to
# SPM deliberately.
flutter config --no-enable-swift-package-manager
# A Mac build holds both processors.
./tool/prefetch_pdfium.sh mac arm64
./tool/prefetch_pdfium.sh mac x64
# Dart symbols and the app's dSYMs go into a separate asset so a Mac crash
# report (App.framework frames are raw offsets) can be read with `atos` /
# `flutter symbolize` (docs/crash-symbols.md). The shipped app is unchanged in
# behaviour; it only drops its own debug info.
flutter build macos --release --split-debug-info=build/macos-symbols \
  --dart-define=ANTHORUM_REPORTS_LINK="${ANTHORUM_REPORTS_LINK:-}"

products=build/macos/Build/Products/Release
app=$(ls -d "$products"/*.app | head -1)
# Gate on bundle contents, not a green build: the SPM regression produced a
# bootable app with three frameworks and no engine.
for part in Frameworks/{typst_flutter,file_picker_darwin,share_plus}.framework \
  PlugIns/{TypstQuickLook,TypstThumbnail}.appex; do
  test -d "$app/Contents/$part" || { echo "FAIL: $part missing from bundle"; exit 1; }
done
for processor in arm64 x86_64; do
  lipo "$app/Contents/MacOS/$(basename "$app" .app)" -verify_arch "$processor" \
    || { echo "FAIL: the app has no $processor part"; exit 1; }
done

rm -rf anthorum-cli
./tool/build_cli.sh anthorum-cli
cp -R anthorum-cli "$app/Contents/Resources/cli"
codesign --force --sign - "$app/Contents/Resources/cli/anthorum" "$app/Contents/Resources/cli/anthorum-engine"
codesign --force --sign - --preserve-metadata=entitlements,flags "$app"
codesign --verify --strict "$app"
tar czf "$out/anthorum-cli-macos-arm64.tar.gz" -C anthorum-cli .
(cd "$out" && shasum -a 256 anthorum-cli-macos-arm64.tar.gz > anthorum-cli-macos-arm64.tar.gz.sha256)
ditto -c -k --keepParent "$app" "$out/Anthorum-macos.zip"
# The in-app updater downloads this zip, deletes the running bundle and replaces
# it. Publish the digest so it can tell a complete download from a truncated or
# substituted one before it touches anything. This is an integrity check, not an
# authenticity one: that needs Developer ID signing and notarization, which this
# build does not do yet.
shasum -a 256 "$out/Anthorum-macos.zip" | awk '{print $1}' > "$out/Anthorum-macos.zip.sha256"

rm -rf macos-symbols
mkdir macos-symbols
cp -R build/macos-symbols/. macos-symbols/
find "$products" -maxdepth 1 -name '*.dSYM' -exec cp -R {} macos-symbols/ \;
test -n "$(ls macos-symbols)" || { echo "FAIL: no macOS symbols"; exit 1; }
echo "$(sed -n 's/^version: *//p' pubspec.yaml) $(git rev-parse HEAD) $(flutter --version --machine | python3 -c 'import json,sys; print(json.load(sys.stdin)["engineRevision"])')" > macos-symbols/BUILD
ditto -c -k --keepParent macos-symbols "$out/Anthorum-macos-symbols.zip"
