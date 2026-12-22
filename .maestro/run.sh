#!/bin/zsh
# Runs the audit flows on a phone. usage: .maestro/run.sh <adb-serial> <out-dir>
# The app is started with adb, not launchApp: on the Huawei P30 (EMUI 10) Maestro's launchApp
# hangs for 120 s. Only the isolated test package is touched; app data is never cleared.
set -u
SERIAL=$1; OUT=$2; PKG=org.anthorum.app.profiletest
ADB=(~/Library/Android/sdk/platform-tools/adb -s $SERIAL)
export JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@17} MAESTRO_CLI_NO_ANALYTICS=1
cd ${0:A:h}; mkdir -p $OUT
front() { $ADB shell dumpsys activity activities | grep -m1 ResumedActivity | sed -E 's/.* ([^ ]+)\/.*/\1/' }
for f in 0*.yaml; do
  n=${f%.yaml}
  $ADB shell am force-stop $PKG; sleep 3   # every flow starts cold, so one failure cannot derail the next
  case $(front) in $PKG|*launcher*) ;; *) echo "REFUSED: $(front) is in front"; exit 1;; esac
  $ADB shell am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n $PKG/org.anthorum.app.MainActivity >/dev/null 2>&1
  t0=$(date +%s)
  ~/.maestro/bin/maestro --device $SERIAL test $f --format junit --output $OUT/$n.xml --debug-output $OUT/debug-$n > $OUT/$n.log 2>&1
  echo "$n exit=$? wall=$(( $(date +%s) - t0 ))s"
done
