#!/bin/bash
# Ask this checkout's code graph: who calls X, what uses type X, what X
# imports and who imports it, where X is declared.
#
#   tool/explore.sh <name | path | path#decl | words> [--depth 2] [--relation calls] [--budget 1500]
#   tool/explore.sh --tests [FILE...]   the tests a change reaches, or `all`
#   tool/explore.sh --recall [words]    the accepted decisions that match
#   tool/explore.sh --dead [PATH] [--limit N]
#                                       code and scripts that nothing, or only
#                                       tests, use
#   tool/explore.sh --cycles            import cycles, imports against the layers, biggest libraries
#   tool/explore.sh --remember "what" --reason "why" --cite PATH --source "PR 1"
#                                       proposes a decision; the owner decides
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
# The accepted decisions: in a cloud session the exported copy (`anthorum facts
# <vault> export`), on the Mac the vault. Private, never in this repository.
records=notes/records/fact
memory="${ANTHORUM_MEMORY:-/mnt/project-files/app-memory}"
[ -d "$memory/$records" ] || [ -n "${ANTHORUM_MEMORY:-}" ] || memory="$HOME/Documents/Anthorum/Vault"
bin="$cache/anthorum"

[ $# -ge 1 ] || { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

# Reads the source files only, so it needs neither Dart nor the map.
[ "$1" != --cycles ] || { shift; exec python3 "$root/tool/cycles.py" "$@"; }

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
    (cd "$core" && dart compile exe bin/anthorum.dart -o "$bin.$$" >/dev/null 2>&1) && mv "$bin.$$" "$bin" || rm -f "$bin" "$bin.$$"
  fi
  if fresh_bin; then cli=("$bin"); else need_dart; cli=(dart run "$core/bin/anthorum.dart"); fi
fi

if [ "$1" = --dead ]; then
  shift
  case "${1:-}" in
    '' | --*) ;;
    *) set -- --under "$@" ;;
  esac
  exec "${cli[@]}" dead-code "$root" "$@"
fi

origin=$(git -C "$root" remote get-url origin 2>/dev/null || true)
repo=$(printf '%s' "$origin" | sed -E 's#^(git@github\.com:|https?://github\.com/)##; s#\.git$##')
case "$repo" in
  # Moved on 2026-12-24; the decisions and the vault's map keep the old id.
  anthorum/anthorum) repo=berlogabob/TypstSeq ;;
  */*) ;;
  *) repo="local/$(basename "$root")" ;;
esac
head=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)
stamp="$head $(git -C "$root" status --porcelain -z --untracked-files=no 2>/dev/null | shasum | cut -c1-16)"
map="$vault/_system/derived/repo-map@1/$(printf '%s' "$repo" | sed 's#/#__#').json"

[ "$1" != --tests ] || rm -f "$cache/stamp"

current() { [ -f "$cache/stamp" ] && [ "$(cat "$cache/stamp")" = "$stamp" ] && [ -f "$map" ]; }
if ! current; then
  mkdir -p "$vault/.anthorum" "$(dirname "$map")"
  # One build at a time: sessions share this folder. The others wait for it; a lock older than
  # five minutes is left over from a build that was stopped.
  lock="$cache/building"
  [ -z "$(find "$lock" -maxdepth 0 -mmin +5 2>/dev/null)" ] || rmdir "$lock" 2>/dev/null || true
  waited=0
  until mkdir "$lock" 2>/dev/null; do
    [ "$waited" -lt 60 ] || { echo "explore: another repo map build is still running" >&2; exit 1; }
    sleep 1
    waited=$((waited + 1))
  done
  trap 'rmdir "$lock" 2>/dev/null || true' EXIT
  if ! current; then
    [ -f "$vault/.anthorum/settings.json" ] || printf '{"version":5}' >"$vault/.anthorum/settings.json"
    # shortcut: always a full build (about 2 s on TypstSeq); per-file update when that gets slow.
    "${cli[@]}" repo-map "$root" --repo "$repo" --commit "$head" --out "$map" >/dev/null 2>&1 ||
      { echo "explore: repo map build failed" >&2; exit 1; }
    printf '%s' "$stamp" >"$cache/stamp"
  fi
  rmdir "$lock" 2>/dev/null || true
  trap - EXIT
fi

# The decisions as they are now; `explore` lists those that cite a file.
rm -rf "${vault:?}/notes" "$vault/_system/decisions"
if [ -d "$memory/$records" ]; then
  mkdir -p "$vault/$records" "$vault/_system/decisions"
  cp "$memory/$records"/*.typ "$vault/$records/" 2>/dev/null || true
  cp "$memory/_system/decisions/facts.jsonl" "$vault/_system/decisions/" 2>/dev/null || true
fi

if [ "$1" = --recall ] || [ "$1" = --remember ]; then
  if [ ! -d "$memory/$records" ]; then
    echo "explore: no decisions at $memory; where the vault is, use MCP recall and remember" >&2
    exit 1
  fi
  action=$1
  shift
  if [ "$action" = --recall ]; then
    exec "${cli[@]}" recall "$vault" "$@" --repo "$repo"
  fi
  if [ -e "$memory/.anthorum" ]; then
    echo "explore: $memory is a vault: propose with MCP remember or anthorum facts <vault> propose" >&2
    exit 1
  fi
  [ $# -ge 1 ] || { echo 'explore: --remember "what we learned" --reason "why" --cite PATH --source "PR 1"' >&2; exit 2; }
  args=("$1" --agent "${ANTHORUM_AGENT:-claude-code}")
  shift
  while [ $# -gt 0 ]; do
    if [ "$1" = --cite ] && [ $# -ge 2 ]; then
      case "$2" in
        *:*) args+=(--cite "$2") ;;
        *) args+=(--cite "$repo:$2") ;;
      esac
      shift 2
    else
      args+=("$1")
      shift
    fi
  done
  said=$("${cli[@]}" facts "$vault" propose "${args[@]}")
  id=${said%%:*}
  cp "$vault/$records/$id.typ" "$memory/$records/"
  echo "$id waits for the owner"
  exit 0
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
