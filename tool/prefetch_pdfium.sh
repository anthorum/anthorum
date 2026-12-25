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

# The library goes into the released app, so the download must be the one that was looked at. After a
# pdfium_dart update: run once, compare the printed sum with the release's assets on GitHub, put it here.
sha256=$(awk -v key="${release//%2F/_} $platform-$arch" '$1 " " $2 == key { print $3 }' <<'SUMS'
chromium_7811 android-arm64 f51539cadeb5135534305b8bdf8685ce2fbe9991dbbc5b35f553108411b9ed14
chromium_7811 win-x64 2e7af12674ac3716cb0e20369bb9fb269ceadfa2f0b0597097a520e6834175a0
chromium_7811 linux-x64 e76e0a37aefb843d56f04657475ce612157021b1ebc53d801f2fbfcc537ccf64
SUMS
)

dest_root=${PDFIUM_DEST_ROOT:-.dart_tool/hooks_runner/shared/pdfium_dart/build}
dest="$dest_root/${release//%2F/_}/$platform-$arch/$filename"
if [[ -f "$dest" ]]; then
  echo "PDFium already present: $dest"
  exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
archive="$tmp/pdfium.tgz"
url="https://github.com/bblanchon/pdfium-binaries/releases/download/$release/pdfium-$platform-$arch.tgz"
curl -fsSL --retry 6 --retry-all-errors --retry-delay 5 "$url" -o "$archive"
if command -v sha256sum >/dev/null; then got=$(sha256sum "$archive"); else got=$(shasum -a 256 "$archive"); fi
got=${got%% *}
if [[ "$got" != "$sha256" ]]; then
  echo "PDFium $release for $platform-$arch has sum $got, expected ${sha256:-(none is written in $0)}" >&2
  exit 1
fi
mkdir -p "$(dirname "$dest")"
tar -xzf "$archive" -C "$tmp" "$member"
mv "$tmp/$member" "$dest"
