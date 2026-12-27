#!/bin/bash
# Ask this checkout's code graph: who calls X, what uses type X, what X
# imports and who imports it, where X is declared.
#
#   tool/explore.sh <name | path | path#decl | words> [--depth 2] [--relation calls] [--budget 1500]
#   tool/explore.sh --tests [FILE...]   the tests a change reaches, or `all`
#   tool/explore.sh --recall [words]    the accepted decisions that match
#   tool/explore.sh --dead [PATH...] [--limit N]
#                                       code, class members and scripts that
#                                       nothing, or only tests, use
#   tool/explore.sh --cycles            import cycles, imports against the layers, biggest libraries
#   tool/explore.sh --audit start|slice|read|status NAME ...
#                                       a total audit: every tracked file, what is read, what is not
#   tool/explore.sh --audit paths [FOLDER...]      paths in documents that lead nowhere
#   tool/explore.sh --audit findings LEDGER [RESULTS]  what became of an audit's findings
#   tool/explore.sh --audit features [NAME]
#                                       the features, or the files, screens, settings,
#                                       guides and tests of one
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

[ $# -ge 1 ] || { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

# Reads the source files only, so it needs neither Dart nor the map.
[ "$1" != --cycles ] || { shift; exec python3 "$root/tool/cycles.py" "$@"; }

# The Dart SDK and core's packages: the offline cache first, then the network.
need_dart() {
  command -v dart >/dev/null 2>&1 ||
    { echo "explore: dart not found; get it with tool/cloud_setup.sh" >&2; exit 1; }
  # One resolution for the app and its packages, at the root (`workspace:` in pubspec.yaml).
  [ -f "$root/.dart_tool/package_config.json" ] && [ -f "$core/.dart_tool/pub/workspace_ref.json" ] && return
  (cd "$core" && { dart pub get --offline >/dev/null 2>&1 || dart pub get >/dev/null; }) ||
    { echo "explore: dart pub get failed in packages/anthorum_core" >&2; exit 1; }
}

# One build at a time: sessions share this folder. The others wait for it; a lock older than five
# minutes is left over from a build that was stopped.
# A file bash itself creates (noclobber): Ubuntu 26.04's mkdir can tell two callers that both made it.
lock="$cache/building.lock"
mine=
work=
clean() {
  [ -z "$mine" ] || rm -f "$lock"
  [ -z "$work" ] || rm -rf "$work"
}
trap clean EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
take_lock() {
  mkdir -p "$cache"
  local waited=0
  until (set -C; : >"$lock") 2>/dev/null; do
    [ $((waited % 50)) -ne 0 ] || [ -z "$(find "$lock" -maxdepth 0 -mmin +5 2>/dev/null)" ] ||
      rm -f "$lock"
    [ "$waited" -lt 3600 ] || { echo "explore: another build is still running" >&2; exit 1; }
    sleep 0.1
    waited=$((waited + 1))
  done
  mine=1
}
drop_lock() { rm -f "$lock"; mine=; }

# A compiled binary (about 4 s to build, then 0.1 s a call instead of 2 s)
# counts only while no core source is newer than it.
fresh_bin() {
  [ -x "$bin" ] && [ -z "$(find "$core/bin" "$core/lib" -name '*.dart' -newer "$bin" -print -quit)" ]
}
if [ -n "${ANTHORUM_CLI:-}" ]; then
  cli=("$ANTHORUM_CLI")
else
  if ! fresh_bin; then
    take_lock
    if ! fresh_bin; then
      need_dart
      (cd "$core" && dart compile exe bin/anthorum.dart -o "$bin.$$" >/dev/null 2>&1) && mv "$bin.$$" "$bin" || rm -f "$bin" "$bin.$$"
    fi
    drop_lock
  fi
  if fresh_bin; then cli=("$bin"); else need_dart; cli=(dart run "$core/bin/anthorum.dart"); fi
fi

if [ "$1" = --dead ]; then
  shift
  under=()
  while [ $# -gt 0 ]; do
    case "$1" in --*) break ;; esac
    under+=(--under "$1")
    shift
  done
  # bash 3.2 calls an empty array unset.
  [ ${#under[@]} -eq 0 ] || set -- "${under[@]}" "$@"
  exec "${cli[@]}" dead-code "$root" "$@"
fi

# docs/dev/audit.md. The state is private (findings can name open holes), so it stays out of git.
if [ "$1" = --audit ]; then
  shift
  audits="${ANTHORUM_AUDITS:-$cache/audits}"
  if [ "${1:-}" = slice ]; then
    work=$(mktemp -d "$cache/call.XXXXXX")
    python3 "$root/tool/cycles.py" --files >"$work/cycles"
    set -- "$@" --cycles "$work/cycles"
  fi
  "${cli[@]}" audit "$root" "$audits" "$@"
  exit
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
stamp="$head $({ git -C "$root" status --porcelain -z --untracked-files=no; git -C "$root" diff HEAD; } 2>/dev/null | shasum | cut -c1-16)"
derived=_system/derived
map="$vault/$derived/repo-map@1/$(printf '%s' "$repo" | sed 's#/#__#').json"

current() { [ -f "$cache/stamp" ] && [ "$(cat "$cache/stamp")" = "$stamp" ] && [ -f "$map" ]; }

# Every call reads a folder of its own: the map as it is now and the decisions, so calls at the same
# time never touch each other's files. The lock covers a build and the links to its files.
find "$cache" -maxdepth 1 -name 'call.*' -mmin +60 -exec rm -rf {} + 2>/dev/null || true
take_lock
work=$(mktemp -d "$cache/call.XXXXXX")
# --tests always builds: the stamp does not see new files that are not added yet.
if [ "$1" = --tests ] || ! current; then
  new="$cache/vault.new"
  rm -rf "$new"
  mkdir -p "$new/.anthorum" "$new/$derived/repo-map@1"
  printf '{"version":5}' >"$new/.anthorum/settings.json"
  # shortcut: always a full build (about 2 s on TypstSeq); per-file update when that gets slow.
  "${cli[@]}" repo-map "$root" --repo "$repo" --commit "$head" --out "$new${map#"$vault"}" >/dev/null 2>&1 ||
    { echo "explore: repo map build failed" >&2; exit 1; }
  rm -rf "$vault"
  mv "$new" "$vault"
  printf '%s' "$stamp" >"$cache/stamp"
fi
(cd "$vault" && find .anthorum "$derived" -type f) | while IFS= read -r f; do
  mkdir -p "$work/$(dirname "$f")"
  ln "$vault/$f" "$work/$f" 2>/dev/null || cp "$vault/$f" "$work/$f"
done
drop_lock
vault=$work

# `explore` lists the decisions that cite a file.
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
    "${cli[@]}" recall "$vault" "$@" --repo "$repo"
    exit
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
# The map keeps the old id, so the checkout is named; its first line then says fresh or STALE.
[ "$1" = --tests ] || set -- "$@" --checkout "$repo=$root"
"${cli[@]}" explore "$vault" "$@"
