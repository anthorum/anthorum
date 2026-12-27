#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <platform> <arch>" >&2
  exit 2
fi

platform=$1
arch=$2
case "$platform" in
  android|linux) member=lib/libpdfium.so ;;
  win) member=bin/pdfium.dll ;;
  mac) member=lib/libpdfium.dylib ;;
  *) echo "Unsupported PDFium platform: $platform" >&2; exit 2 ;;
esac
if [[ ! "$arch" =~ ^[A-Za-z0-9_-]+$ ]]; then
  echo "Invalid PDFium architecture: $arch" >&2
  exit 2
fi
filename=${member##*/}

lock_version=$(awk '
  /^  pdfium_dart:$/ { found=1; next }
  found && /^  [^ ]/ { exit }
  found && /version:/ { gsub(/[" ]/, "", $2); print $2; exit }
' pubspec.lock)
if [[ -z "$lock_version" ]]; then
  echo "pdfium_dart version not found in pubspec.lock" >&2
  exit 1
fi

cache=${PUB_CACHE:-}
if [[ -z "$cache" ]]; then
  if [[ -n "${LOCALAPPDATA:-}" ]]; then
    cache="$LOCALAPPDATA/Pub/Cache"
  else
    cache="$HOME/.pub-cache"
  fi
fi
# Git Bash on Windows: PUB_CACHE/LOCALAPPDATA come with backslashes.
if command -v cygpath >/dev/null 2>&1; then cache=$(cygpath -u "$cache"); fi
hook="$cache/hosted/pub.dev/pdfium_dart-$lock_version/hook/build.dart"
[[ -f "$hook" ]] || flutter pub get
if [[ ! -f "$hook" ]]; then
  echo "Missing $hook after flutter pub get" >&2
  exit 1
fi
release=$(sed -n "s/^const _pdfiumRelease = '\([^']*\)';$/\1/p" "$hook" | head -n 1)
if [[ -z "$release" ]]; then
  echo "Could not read _pdfiumRelease from $hook" >&2
  exit 1
fi

# The library goes into the released app, so it must be the one that was looked at. The sums are of the
# download and of the library in it. After a pdfium_dart update: run once, compare the printed sum with the
# release's assets on GitHub, put it here; run again for the second one.
read -r archive_sum library_sum < <(awk -v key="${release//%2F/_} $platform-$arch" '$1 " " $2 == key { print $3, $4 }' <<'SUMS'
chromium_7811 android-arm64 f51539cadeb5135534305b8bdf8685ce2fbe9991dbbc5b35f553108411b9ed14 ef8c440d29e2a0820a65554487d23020bd88756ee2d6aad8f8fb59bab3b2eb14
chromium_7811 android-x64 23faaf6f993a39524d9dc7fafbb760e295f8bd5e9ffa46139bad2299fb5c80f3 dd8c2880d41baf4c6406d5d2bf0c1beffe42b45e756ff08a9c612ad35d5a5c64
chromium_7811 win-x64 2e7af12674ac3716cb0e20369bb9fb269ceadfa2f0b0597097a520e6834175a0 019b6ee6e54e5508002e43c5199b00f6caca26d32dd23c7bb229ff6855cd5394
chromium_7811 linux-x64 e76e0a37aefb843d56f04657475ce612157021b1ebc53d801f2fbfcc537ccf64 d106072a29b3689a5d6739948f98a97fe3ec82f5a1c309dc44e86f6c549fb44e
chromium_7811 mac-arm64 f9bbf1ebdc459e5f5ff25b2d457cc21db55ebfc0cf3d89fc1b90ce5445dac394 9f2b17bc233ee8ed2fa0fc794d39015f419bd22d8264c6bbb023365daa221fb5
chromium_7811 mac-x64 b31565aacda1f84393cd98438b06b49f21124888785e7dd1ddf015fa4406bd80 2c3d717277e2c9bdb1cc032045ea70bb1ebec0d19a32319a56b332cdaed7bf82
SUMS
) || true

sum_of() {
  local line
  if command -v sha256sum >/dev/null; then line=$(sha256sum <"$1"); else line=$(shasum -a 256 <"$1"); fi
  echo "${line%% *}"
}

# expect <sum> <file> <what it is>
expect() {
  local got
  got=$(sum_of "$2")
  [[ "$got" == "$1" ]] && return
  echo "$3 of PDFium $release for $platform-$arch has sum $got, expected ${1:-(none is written in $0)}" >&2
  return 1
}

dest_root=${PDFIUM_DEST_ROOT:-.dart_tool/hooks_runner/shared/pdfium_dart/build}
dest="$dest_root/${release//%2F/_}/$platform-$arch/$filename"
if [[ -f "$dest" ]]; then
  if expect "${library_sum:-}" "$dest" "The library already here"; then
    echo "PDFium already present: $dest"
    exit 0
  fi
  echo "Downloading it again." >&2
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
archive="$tmp/pdfium.tgz"
url="https://github.com/bblanchon/pdfium-binaries/releases/download/$release/pdfium-$platform-$arch.tgz"
curl -fsSL --retry 6 --retry-all-errors --retry-delay 5 --connect-timeout 30 --max-time 900 "$url" -o "$archive"
expect "${archive_sum:-}" "$archive" "The download"
tar -xzf "$archive" -C "$tmp" "$member"
expect "${library_sum:-}" "$tmp/$member" "The library"
mkdir -p "$(dirname "$dest")"
# Whole or not at all: the build takes any file it finds under this name.
cp "$tmp/$member" "$dest.part"
mv -f "$dest.part" "$dest"
