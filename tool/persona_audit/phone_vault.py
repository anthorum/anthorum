"""Puts the test vault on the phone back as it was, without sending it over the cable again.

With 50,000 files a full push takes many minutes, and the roles need a fresh vault after everything they typed.
So the phone keeps an untouched copy (`--phone-seed <folder>`), and a reset undoes only what changed since the last
one. The app must be stopped."""
import shlex
import subprocess
import tempfile
from pathlib import Path

SCRIPT = r'''set -e
vault=$1; seed=$2; stamp=$seed.stamp; list=$seed.list
[ -f "$seed/.made-up" ] || { echo "no made-up vault in $seed"; exit 1; }
if [ ! -f "$stamp" ] || [ ! -f "$vault/.made-up" ]; then
  mkdir -p "$vault"
  find "$vault" -mindepth 1 -delete
  cp -r "$seed/." "$vault/"
  (cd "$seed" && find . -type f | sort) > "$list"
  echo "full copy"
else
  cd "$vault"
  # what the app itself writes stays: without its saved index it reads all notes again (21 minutes, P30 2026-12-23)
  find . -type f -newer "$stamp" ! -path './_index/*' ! -path './_system/packages/*' ! -path './_system/*.typ' > "$list.changed"
  while IFS= read -r f; do
    if [ -f "$seed/$f" ]; then cp "$seed/$f" "$f"; else rm -f "$f"; fi
  done < "$list.changed"
  find . -type f | sort | comm -23 "$list" - > "$list.gone"
  while IFS= read -r f; do
    mkdir -p "${f%/*}"; cp "$seed/$f" "$f"
  done < "$list.gone"
  echo "restored $(wc -l < "$list.changed") changed, $(wc -l < "$list.gone") missing"
fi
sleep 1
touch "$stamp"
echo reset-done
'''
ON_PHONE = "/data/local/tmp/anthorum_reset.sh"


def reset(adb, vault, seed):
    """[adb] is the command with the phone's serial, such as ["adb", "-s", "X"]."""
    if not vault.endswith("/TyLogPersonaVault") or seed.startswith(vault):
        raise SystemExit(f"{vault} is not the test vault")
    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / "reset.sh"
        script.write_text(SCRIPT, encoding="utf-8")
        subprocess.run([*adb, "push", str(script), ON_PHONE], check=True, capture_output=True)
    # the first copy of 50,000 files takes minutes
    run = subprocess.run([*adb, "shell", f"sh {ON_PHONE} {shlex.quote(vault)} {shlex.quote(seed)}"], capture_output=True, text=True, timeout=3600)
    said = run.stdout + run.stderr
    if "reset-done" not in said:
        raise SystemExit(f"the test vault was not reset: {said.strip()[-300:]}")
    print("vault:", said.split("reset-done")[0].strip(), flush=True)
