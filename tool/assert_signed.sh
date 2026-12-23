#!/bin/sh
# Fails unless the APK is signed with Anthorum's release certificate (#46).
#
# Same shape as assert_source_built.sh: a build signed with the wrong key goes
# green, installs on a clean phone and launches, but cannot update an existing
# install (Android refuses a different signer), so users would be stuck.
#
# Usage: tool/assert_signed.sh <apk or aab>
set -eu

expected=acde2cbfcfc98f4a39319703f4f6707c3c612abe9b6c2460a204b0c07fc5f4d7
apk="${1:?usage: $0 <apk or aab>}"

sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
# Newest first, but fall back: the newest build-tools may need a newer Java than
# the job has, and then it prints nothing (0.34.0 release run 47570457362).
actual=""
errors=""
case "$apk" in
*.aab)
  # apksigner reads APKs only; a bundle carries a plain jar signature.
  out=$(keytool -printcert -jarfile "$apk" 2>&1) || true
  actual=$(printf '%s\n' "$out" | sed -n 's/^.*SHA256: //p' | head -1 | tr -d ': ' | tr 'A-F' 'a-f')
  errors="
keytool: $(printf '%s' "$out" | head -3)"
  ;;
*)
  for apksigner in $(ls -d "$sdk"/build-tools/*/apksigner 2>/dev/null | sort -rV); do
    out=$("$apksigner" verify --print-certs "$apk" 2>&1) || true
    actual=$(printf '%s\n' "$out" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')
    [ -n "$actual" ] && break
    errors="$errors
$apksigner: $(printf '%s' "$out" | head -3)"
  done
  ;;
esac
[ -z "$actual" ] && [ -n "$errors" ] && echo "signature check output:$errors" >&2
if [ "$actual" != "$expected" ]; then
  echo "FAIL: $apk is signed with '${actual:-nothing}', expected the release key $expected" >&2
  exit 1
fi
echo "ok: $apk carries the release certificate"
