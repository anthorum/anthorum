#!/bin/bash
# W64.51: render typst/packages/anthorum-diagram/*/tests/*.typ to PNG and compare sha256 with
# tool/diagram_goldens.sha256. --update rewrites the file. PNGs are not committed.
# Typst's embedded fonts only (--ignore-system-fonts), so hashes do not depend on the machine.
set -u
cd "$(dirname "$0")/.." || exit 1
gold=tool/diagram_goldens.sha256
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rc=0
for t in typst/packages/anthorum-diagram/*/tests/*.typ; do
  n=$(basename "$(dirname "$(dirname "$t")")")-$(basename "$t" .typ)
  typst compile --root . --ignore-system-fonts --ppi 40 "$t" "$out/$n-{p}.png" || { echo "FAIL: $t"; rc=1; }
done
[ $rc -eq 0 ] || exit 1
new=$(cd "$out" && for f in $(ls | LC_ALL=C sort); do shasum -a 256 "$f"; done)
if [ "${1:-}" = "--update" ]; then
  printf '%s\n' "$new" > "$gold"; echo "updated $gold ($(wc -l < "$gold" | tr -d ' ') files)"; exit 0
fi
if diff <(printf '%s\n' "$new") "$gold" > /dev/null; then echo "goldens ok"; else
  echo "FAIL: diagram goldens differ (rerun with --update if intended):"; diff <(printf '%s\n' "$new") "$gold"; exit 1
fi
