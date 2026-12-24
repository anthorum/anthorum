#!/bin/bash
# Flutter, Typst and the packages for a cloud session, so that the repo map
# (tool/explore.sh) and the tests run there. About 2 minutes the first time,
# seconds when everything is in place.
#
#   bash tool/cloud_setup.sh            # in a session, from the checkout
#
# As the setup script of a cloud environment it is kept between sessions as
# long as it ends within about five minutes. Versions come from the CI action.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
action="$root/.github/actions/flutter/action.yml"
version() { sed -n "s/.*$1: *\([0-9.]*\).*/\1/p" "$action" | head -1; }
flutter_version=$(version flutter-version)
typst_version=$(version typst-version)
sdk=/opt/flutter-$flutter_version

if [ "$(uname -sm)" != "Linux x86_64" ]; then
  echo "cloud_setup: for Linux x64 cloud sessions only" >&2; exit 1
fi

install_flutter() {
  [ -x "$sdk/bin/flutter" ] && return
  rm -rf "$sdk.part" && mkdir -p "$sdk.part"
  curl -fsSL --retry 3 "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_$flutter_version-stable.tar.xz" |
    tar xJ -C "$sdk.part" --strip-components=1
  mv "$sdk.part" "$sdk"
}

# The typst command line tool, from GitHub's release page.
install_typst() {
  typst --version 2>/dev/null | grep -qF "typst $typst_version" && return
  curl -fsSL --retry 3 "https://github.com/typst/typst/releases/download/v$typst_version/typst-x86_64-unknown-linux-musl.tar.xz" |
    tar xJ -C /usr/local/bin --strip-components=1 --wildcards '*/typst'
}

install_flutter & flutter_job=$!
install_typst & typst_job=$!
wait "$flutter_job"
wait "$typst_job" || echo "cloud_setup: typst was not installed; tests that call it will fail" >&2

git config --global --get-all safe.directory | grep -qxF "$sdk" ||
  git config --global --add safe.directory "$sdk"
ln -sf "$sdk/bin/flutter" "$sdk/bin/dart" /usr/local/bin/
cd "$root"
flutter --disable-analytics >/dev/null 2>&1 || true
ANTHORUM_SKIP_SOURCE_BUILD=1 ./tool/setup_typst_native.sh >/dev/null
for package in anthorum_core anthorum_scan button_walk; do
  (cd "packages/$package" && flutter pub get >/dev/null)
done
echo "cloud_setup: Flutter $flutter_version, $(typst --version 2>/dev/null || echo 'no typst'), packages ready"
