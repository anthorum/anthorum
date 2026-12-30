#!/usr/bin/env bash
set -euo pipefail
image="system-images;android-34;google_apis;x86_64"
sdk=$ANDROID_HOME
export ANDROID_AVD_HOME=$HOME/.android/avd PATH="$sdk/platform-tools:$PATH"
mkdir -p "$ANDROID_AVD_HOME"
sudo chmod 666 /dev/kvm
sudo apt-get install -y -q rclone imagemagick ffmpeg >/dev/null
pip install -q pillow numpy --break-system-packages 2>/dev/null || pip install -q pillow numpy
yes | "$sdk/cmdline-tools/latest/bin/sdkmanager" --install emulator platform-tools "$image" >/dev/null || true
echo no | "$sdk/cmdline-tools/latest/bin/avdmanager" create avd --force -n ci -k "$image" -d pixel_6 >/dev/null
"$sdk/emulator/emulator" -avd ci -no-window -no-audio -no-boot-anim -no-snapshot -memory 4096 -gpu swiftshader_indirect >emulator.log 2>&1 &
trap 'kill %1 2>/dev/null || true' EXIT
timeout 600 adb wait-for-device shell 'until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 2; done'
adb root; sleep 3; adb wait-for-device
python3 tool/persona_audit/make_vault.py /tmp/dav/vault --scale 0.05 | tail -1
python3 tool/emu/dav.py /tmp/dav 8099 >/tmp/dav.log 2>&1 &
adb reverse tcp:8099 tcp:8099
python3 -u tool/emu/walk.py
