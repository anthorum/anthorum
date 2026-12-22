#!/bin/bash
# Ask this checkout's code graph: who calls X, what uses type X, what X
# imports and who imports it, where X is declared.
#
#   tool/explore.sh <name | path | path#decl | words> [--depth 2] [--relation calls] [--budget 1500]
#   tool/explore.sh --tests [FILE...]   the tests a change reaches, or `all`
#
# Builds the repo map from the files on disk (no network, no token) into
# .anthorum-explore/ (git-ignored) and rebuilds it only when HEAD or the
# tracked files changed. Needs only the Dart SDK: compiles the CLI into
# .anthorum-explore/ when core changed (ANTHORUM_CLI overrides; `dart run` if
# compiling fails). bash 3.2 compatible.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
core="$root/packages/anthorum_core"
cache="$root/.anthorum-explore"
vault="$cache/vault"
bin="$cache/anthorum"

[ $# -ge 1 ] || { sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

# The Dart SDK and core's packages: the offline cache first, then the network.
need_dart() {
  command -v dart >/dev/null 2>&1 ||
    { echo "explore: dart not found; get it with tool/cloud_setup.sh" >&2; exit 1; }
  [ -f "$core/.dart_tool/package_config.json" ] && return
  (cd "$core" && { dart pub get --offline >/dev/null 2>&1 || dart pub get >/dev/null; }) ||
    { echo "explore: dart pub get failed in packages/anthorum_core" >&2; exit 1; }
}

# A compiled binary (about 4 s to build, then 0.1 s a call instead of 2 s)
# counts only while no core source is newer than it.
fresh_bin() {
  [ -x "$bin" ] && [ -z "$(find "$core/bin" "$core/lib" -name '*.dart' -newer "$bin" -print -quit)" ]
}
if [ -n "${ANTHORUM_CLI:-}" ]; then
  cli=("$ANTHORUM_CLI")
else
  if ! fresh_bin; then
    need_dart
    mkdir -p "$cache"
    (cd "$core" && dart compile exe bin/anthorum.dart -o "$bin" >/dev/null 2>&1) || rm -f "$bin"
  fi
  if fresh_bin; then cli=("$bin"); else need_dart; cli=(dart run "$core/bin/anthorum.dart"); fi
fi

origin=$(git -C "$root" remote get-url origin 2>/dev/null || true)
repo=$(printf '%s' "$origin" | sed -E 's#^(git@github\.com:|https?://github\.com/)##; s#\.git$##')
case "$repo" in
  */*) ;;
  *) repo="local/$(basename "$root")" ;;
esac
head=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)
stamp="$head $(git -C "$root" status --porcelain -z --untracked-files=no 2>/dev/null | shasum | cut -c1-16)"
map="$vault/_system/derived/repo-map@1/$(printf '%s' "$repo" | sed 's#/#__#').json"

[ "$1" != --tests ] || rm -f "$cache/stamp"

if [ ! -f "$cache/stamp" ] || [ "$(cat "$cache/stamp")" != "$stamp" ] || [ ! -f "$map" ]; then
  mkdir -p "$vault/.anthorum" "$(dirname "$map")"
  [ -f "$vault/.anthorum/settings.json" ] || printf '{"version":5}' >"$vault/.anthorum/settings.json"
  # shortcut: always a full build (about 2 s on TypstSeq); per-file update when that gets slow.
  "${cli[@]}" repo-map "$root" --repo "$repo" --commit "$head" --out "$map" >/dev/null 2>&1 ||
    { echo "explore: repo map build failed" >&2; exit 1; }
  printf '%s' "$stamp" >"$cache/stamp"
fi

# --tests: paths given from another folder are made absolute before the cd.
if [ "$1" = --tests ]; then
  args=(--tests)
  shift
  for f in "$@"; do
    case "$f" in
      /*) ;;
      *) [ ! -e "$f" ] || f="$(cd "$(dirname "$f")" && pwd)/$(basename "$f")" ;;
    esac
    args+=("$f")
  done
  set -- "${args[@]}"
fi

cd "$root"
exec "${cli[@]}" explore "$vault" "$@"
