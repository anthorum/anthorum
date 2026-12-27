#!/usr/bin/env bash
# Fails if any ELF file in a Linux bundle needs a newer glibc than the given
# version. A build on a newer runner silently raises the minimum, and the app
# then will not start on older distros (MX Linux, Debian 12).
# Usage: tool/assert_glibc.sh <bundle-dir or file> <max-glibc-version>
set -euo pipefail
dir=${1:?bundle dir}
max=${2:?max glibc version}
bad=0
checked=0
# Without these the loop below would look at nothing and pass.
command -v objdump >/dev/null || { echo "::error::objdump is missing (binutils)"; exit 1; }
[ -e "$dir" ] || { echo "::error::nothing at $dir"; exit 1; }
# A folder that can't be opened hides its files: that is no pass either.
list=$(mktemp)
trap 'rm -f "$list"' EXIT
find "$dir" -type f -print0 >"$list" || { echo "::error::cannot look at all of $dir"; exit 1; }
while IFS= read -r -d '' f; do
  [ -r "$f" ] || { echo "::error::cannot read $f"; bad=1; continue; }
  head -c 4 "$f" | LC_ALL=C grep -qa '^.ELF' || continue
  # A static file has no dynamic symbols, so it needs no glibc.
  symbols=$(LC_ALL=C objdump -T "$f" 2>&1) || case "$symbols" in
    *"not a dynamic object"*) ;;
    *) echo "::error::objdump cannot read $f: $symbols"; bad=1; continue ;;
  esac
  checked=$((checked + 1))
  need=$(printf '%s' "$symbols" | grep -oE 'GLIBC_[0-9]+(\.[0-9]+)+' | sed 's/GLIBC_//' | sort -uV | tail -1 || true)
  [ -z "$need" ] && continue
  if [ "$(printf '%s\n%s\n' "$need" "$max" | sort -V | tail -1)" != "$max" ]; then
    echo "::error::$f needs glibc $need (max $max)"
    bad=1
  fi
done <"$list"
[ "$checked" -gt 0 ] || { echo "::error::no ELF file at $dir"; exit 1; }
[ "$bad" = 0 ] && echo "All $checked ELF files in $dir need glibc $max or older."
exit "$bad"
