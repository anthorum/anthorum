#!/bin/zsh
# Persona journeys on a phone (persona fleet, layer 2; tool/persona_audit/README.md).
# usage: .maestro/personas/run.sh <adb-serial> <out-dir> <persona-id>
# Runs on the made-up seed vault only (test/personas/seed/README.md). Starts the app with adb
# (Maestro's launchApp hangs on EMUI), every flow cold; only the .profiletest package is touched.
set -u
SERIAL=$1; OUT=${2:A}; P=$3; PKG=org.anthorum.app.profiletest
ADB=(~/Library/Android/sdk/platform-tools/adb -s $SERIAL)
export JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@17} MAESTRO_CLI_NO_ANALYTICS=1
cd ${0:A:h}/$P; mkdir -p $OUT
front() { $ADB shell dumpsys activity activities | grep -m1 ResumedActivity | sed -E 's/.* ([^ ]+)\/.*/\1/' }
for f in 0*.yaml; do
  n=${f%.yaml}
  $ADB shell am force-stop $PKG; sleep 3
  case $(front) in $PKG|*launcher*) ;; *) echo "REFUSED: $(front) is in front"; exit 1;; esac
  $ADB shell am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n $PKG/org.anthorum.app.MainActivity >/dev/null 2>&1
  t0=$(date +%s)
  ~/.maestro/bin/maestro --device $SERIAL test $f --format junit --output $OUT/$P-$n.xml \
    --debug-output $OUT/debug-$P-$n --test-output-dir $OUT/shots > $OUT/$P-$n.log 2>&1
  echo "$P/$n exit=$? wall=$(( $(date +%s) - t0 ))s"
done
