#!/usr/bin/env bash
# The Kotlin tests of android/app/src/androidTest on a fresh emulator, for CI
# (.github/workflows/android-test.yml; needs Linux with KVM and ANDROID_HOME).
set -euo pipefail
cd "$(dirname "$0")/.."
image="system-images;android-34;google_apis;x86_64"
sdk=$ANDROID_HOME
export ANDROID_AVD_HOME=${ANDROID_AVD_HOME:-$HOME/.android/avd}
mkdir -p "$ANDROID_AVD_HOME"

sudo chmod 666 /dev/kvm
yes | "$sdk/cmdline-tools/latest/bin/sdkmanager" --install emulator platform-tools "$image" >/dev/null || true
echo no | "$sdk/cmdline-tools/latest/bin/avdmanager" create avd --force -n ci -k "$image" >/dev/null

# Built first: the emulator needs the processors for itself while it starts.
flutter build apk --debug --config-only
tests=org.anthorum.app.SafBridgeWriteTest,org.anthorum.app.ScreenshotsBridgeTest,org.anthorum.app.WaitingSharesTest,org.anthorum.app.BluetoothLinkTest
gradle() {
  (cd android && ./gradlew "$@" -Ptarget-platform=android-x64 \
    "-Pandroid.testInstrumentationRunnerArguments.class=$tests")
}
gradle :app:assembleDebug :app:assembleDebugAndroidTest

"$sdk/emulator/emulator" -avd ci -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect >emulator.log 2>&1 &
trap 'kill %1 2>/dev/null || true' EXIT
adb=$sdk/platform-tools/adb
if ! timeout 600 "$adb" wait-for-device shell 'until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 2; done'; then
  tail -50 emulator.log
  echo "::error::the emulator did not start"
  exit 1
fi
gradle :app:connectedDebugAndroidTest

# A filter that matches nothing passes too.
python3 - <<'COUNT'
import sys, xml.etree.ElementTree as ET
from pathlib import Path
found = [ET.parse(f).getroot() for f in Path("build/app/outputs/androidTest-results").rglob("TEST-*.xml")]
suites = [s for r in found for s in r.iter("testsuite")]
total, bad = (sum(int(s.get(k, 0)) for s in suites for k in keys) for keys in (("tests",), ("failures", "errors", "skipped")))
print(f"{total} tests, {bad} not passed")
sys.exit(total < 20 or bad > 0)
COUNT

# A share nobody answered comes back once after Android closed the app in the
# background. Android itself gives the old intent again, so no test inside the
# app can show it.
"$adb" install -r -t build/app/outputs/apk/debug/app-debug.apk >/dev/null
app=$("$adb" shell pm list packages org.anthorum.app | tr -d '\r' | sed 's/^package://' | grep -v '\.test$' | head -1)
main=$app/org.anthorum.app.MainActivity
"$adb" shell am start -W -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT kept -n "$main"
sleep 10
"$adb" shell input keyevent KEYCODE_HOME
sleep 5
"$adb" logcat -c
"$adb" shell am kill "$app"
sleep 2
if [ -n "$("$adb" shell pidof "$app" || true)" ]; then
  echo "::error::the app was not closed"
  exit 1
fi
# From the recent apps, as a person does; a start by its icon is a new one.
read -r width height < <("$adb" shell wm size | tr -d '\r' | sed -n 's/.*: \([0-9]*\)x\([0-9]*\)/\1 \2/p' | tail -1)
"$adb" shell input keyevent KEYCODE_APP_SWITCH
sleep 5
"$adb" shell input tap $((width / 2)) $((height / 2))
sleep 15
"$adb" logcat -d -s Anthorum | tee waiting.log
grep -q "Shares still waiting: 1" waiting.log || {
  "$adb" shell dumpsys activity activities | grep -iE "resumed|Task\{" | head -20
  echo "::error::the share did not come back"
  exit 1
}

# The kind of network decides when sync may run (NetworkBridge.kt). The phone
# roams once its carrier's settings call its own network a foreign one.
network() {
  for _ in $(seq 45); do
    "$adb" logcat -d -s Anthorum | grep "Network: " | tail -1 | grep -q "Network: $1" && return
    sleep 2
  done
  "$adb" logcat -d -s Anthorum | grep "Network: " || true
  "$adb" shell dumpsys telephony.registry | grep -m3 "mServiceState" | cut -c1-900
  "$adb" shell settings list global | grep -i roaming || true
  echo "::error::the app did not hear of the network: $1"
  exit 1
}
"$adb" root >/dev/null
"$adb" wait-for-device
"$adb" shell settings put global data_roaming 1
"$adb" shell settings put global data_roaming1 1
"$adb" shell svc data enable
"$adb" shell svc wifi disable
network mobile
"$adb" shell cmd phone cc set-value -p gsm_roaming_networks_string_array "$("$adb" shell getprop gsm.operator.numeric | tr -d '\r' | cut -d, -f1)"
"$adb" emu gsm voice roaming
"$adb" emu gsm data roaming
network roaming
"$adb" shell svc wifi enable
network wifi
echo "The app hears of Wi-Fi, mobile data and roaming"
