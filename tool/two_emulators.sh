#!/usr/bin/env bash
# Feature: p2p
# Two Android 14 emulators, ready to use as emulator-5554 and emulator-5556,
# for CI (.github/workflows/bluetooth.yml; needs Linux with KVM and ANDROID_HOME).
set -euo pipefail
image="system-images;android-34;google_apis;x86_64"
sdk=$ANDROID_HOME
export ANDROID_AVD_HOME=${ANDROID_AVD_HOME:-$HOME/.android/avd}
mkdir -p "$ANDROID_AVD_HOME"

sudo chmod 666 /dev/kvm
yes | "$sdk/cmdline-tools/latest/bin/sdkmanager" --install emulator platform-tools "$image" >/dev/null || true
for port in 5554 5556; do
  echo no | "$sdk/cmdline-tools/latest/bin/avdmanager" create avd --force -n "phone$port" -k "$image" -d pixel_6 >/dev/null
  nohup "$sdk/emulator/emulator" -avd "phone$port" -port $port -no-window -no-audio -no-boot-anim \
    -no-snapshot -memory 3072 -cores 2 -gpu swiftshader_indirect >"emulator-$port.log" 2>&1 &
done
adb=$sdk/platform-tools/adb
[ -z "${GITHUB_PATH:-}" ] || echo "$sdk/platform-tools" >>"$GITHUB_PATH"
for port in 5554 5556; do
  if ! timeout 600 "$adb" -s "emulator-$port" wait-for-device shell 'until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 2; done'; then
    tail -50 "emulator-$port.log"
    echo "::error::emulator $port did not start"
    exit 1
  fi
  "$adb" -s "emulator-$port" shell settings put global hide_error_dialogs 1
done
# The first minute after the start is the busiest.
sleep 30
