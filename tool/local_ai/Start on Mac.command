#!/bin/bash
# Gets uv (a small program that runs the rest) into this folder once, checks it, and starts Local AI.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=0.11.32
case "$(uname -m)" in
  arm64) FILE=uv-aarch64-apple-darwin; SUM=ed336d0ba49db8ef89b2b41fffa372ce63bd032f22a56f001c265891aec32829 ;;
  *) FILE=uv-x86_64-apple-darwin; SUM=77f5ca26c0de20e992a3677a174fe1121ee25c36f9b1434a863f75bf077a05eb ;;
esac
if [ ! -x "runtime/$VERSION/uv" ]; then
  echo "Downloading a small helper program (once)..."
  mkdir -p "runtime/$VERSION"
  curl -fL --retry 3 --progress-bar -o runtime/uv.tar.gz "https://github.com/astral-sh/uv/releases/download/$VERSION/$FILE.tar.gz"
  echo "$SUM  runtime/uv.tar.gz" | shasum -a 256 -c - >/dev/null || { echo "The download is damaged. Start this again."; rm -f runtime/uv.tar.gz; exit 1; }
  tar -xzf runtime/uv.tar.gz -C "runtime/$VERSION" --strip-components 1
  rm -f runtime/uv.tar.gz
fi
export UV_CACHE_DIR="$PWD/runtime/cache" UV_PYTHON_INSTALL_DIR="$PWD/runtime/python" UV_NO_CONFIG=1
"runtime/$VERSION/uv" run --quiet --no-project --managed-python --python 3.13 --script app/local_ai.py "${@:-start}" || true
echo
read -r -p "Press Enter to close." _ || true
