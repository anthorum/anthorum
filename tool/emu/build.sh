#!/usr/bin/env bash
# Both apps as the test app (org.anthorum.app.profiletest) for x86_64, signed
# with the same debug key, so that one installs over the other.
set -euo pipefail
mkdir -p ~/apks
for v in OLD CAND; do
  git fetch -q origin "${!v}"; w=$RUNNER_TEMP/$v
  git worktree add -q --detach "$w" "${!v}"
  cp tool/setup_typst_native.sh "$w/tool/setup_typst_native.sh"
  (
    cd "$w"
    ANTHORUM_SKIP_HOST=1 ANTHORUM_ANDROID_ABIS=x86_64 ./tool/setup_typst_native.sh 2>&1 | tail -5
    ./tool/prefetch_pdfium.sh android x64
    export ORG_GRADLE_PROJECT_tylogProfileSuffix=.profiletest
    flutter build apk --profile --target-platform android-x64 2>&1 | tail -5
    cp build/app/outputs/flutter-apk/app-profile.apk ~/apks/$v.apk
    rm -rf build packages/typst_flutter/.native-build-*
  )
done
ls -la ~/apks
