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
# Sums of the two downloads; a new version in the CI action needs its own here (Flutter's are in
# releases_linux.json, for Typst: sha256sum of the release's file).
flutter_sum=6ea2d806fd57269ae783e6788e2a81fc26eaad782f1e0d0ff38623bb765ff9f5  # 3.50.0
typst_sum=59b207df01be2dab9f13e80f73d04d7ff8273ffd46b3dd1b9eef5c60f3eeabea  # 0.15.0

if [ "$(uname -sm)" != "Linux x86_64" ]; then
  echo "cloud_setup: for Linux x64 cloud sessions only" >&2; exit 1
fi

# download <url> <sum> <file>
download() {
  curl -fsSL --retry 3 "$1" -o "$3"
  echo "$2  $3" | sha256sum --check --quiet || { echo "cloud_setup: $1 is not the file with the sum in this script" >&2; return 1; }
}

install_flutter() {
  [ -x "$sdk/bin/flutter" ] && return
  rm -rf "$sdk.part" && mkdir -p "$sdk.part"
  download "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_$flutter_version-stable.tar.xz" \
    "$flutter_sum" "$sdk.part.tar.xz" || return 1
  tar xJf "$sdk.part.tar.xz" -C "$sdk.part" --strip-components=1 || return 1
  rm -f "$sdk.part.tar.xz"
  mv "$sdk.part" "$sdk"
}

# The typst command line tool, from GitHub's release page.
install_typst() {
  typst --version 2>/dev/null | grep -qF "typst $typst_version" && return
  file=$(mktemp)
  download "https://github.com/typst/typst/releases/download/v$typst_version/typst-x86_64-unknown-linux-musl.tar.xz" \
    "$typst_sum" "$file" || return 1
  tar xJf "$file" -C /usr/local/bin --strip-components=1 --wildcards '*/typst' || return 1
  rm -f "$file"
}

install_flutter & flutter_job=$!
install_typst & typst_job=$!
wait "$flutter_job"
wait "$typst_job" || echo "cloud_setup: typst was not installed; tests that call it will fail" >&2

git config --global --get-all safe.directory | grep -qxF "$sdk" ||
  git config --global --add safe.directory "$sdk"
ln -sf "$sdk/bin/flutter" "$sdk/bin/dart" /usr/local/bin/
cd "$root"
# All commit messages without the old files: tool/lessons.py and `tool/roadmap.py merged` read them.
[ "$(git rev-parse --is-shallow-repository)" = false ] || git fetch -q --unshallow --filter=tree:0 origin ||
  echo "cloud_setup: only the newest commits are here; tool/lessons.py finds less" >&2
python3 -c 'import sys; sys.path.insert(0, "tool"); import main_folder; main_folder.hooks()'
flutter --disable-analytics >/dev/null 2>&1 || true
ANTHORUM_SKIP_SOURCE_BUILD=1 ./tool/setup_typst_native.sh >/dev/null
# The app's `pub get` in that script covers its packages; this one is not in the workspace.
(cd packages/button_walk && flutter pub get >/dev/null)
echo "cloud_setup: Flutter $flutter_version, $(typst --version 2>/dev/null || echo 'no typst'), packages ready"
