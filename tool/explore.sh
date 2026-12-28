#!/bin/bash
# What search cannot answer about this checkout: unused code, import cycles, the tests a
# change needs, and the list of a total audit. For a name or a text, use grep.
#
#   tool/explore.sh --dead [PATH...] [--limit N]
#                                       code, class members and scripts that
#                                       nothing, or only tests, use
#   tool/explore.sh --cycles            import cycles, imports against the layers, biggest libraries
#   tool/explore.sh --tests [FILE...]   the tests a change reaches, or `all`
#   tool/explore.sh --audit start|slice|read|status NAME ...
#                                       a total audit: every tracked file, what is read, what is not
#   tool/explore.sh --audit paths [FOLDER...]      paths in documents that lead nowhere
#   tool/explore.sh --audit findings LEDGER [RESULTS]  what became of an audit's findings
#   tool/explore.sh --audit features [NAME]
#                                       the features, or the files, screens, settings,
#                                       guides and tests of one
#
# Reads the files on disk, always as they are now (no network, no token). Needs only the Dart
# SDK: compiles the CLI into .anthorum-explore/ (git-ignored) when core changed (ANTHORUM_CLI
# overrides; `dart run` if compiling fails). bash 3.2 compatible.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
core="$root/packages/anthorum_core"
cache="$root/.anthorum-explore"
bin="$cache/anthorum"

case "${1:-}" in
  --dead | --cycles | --tests | --audit) ;;
  "") sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  *) echo "explore: no such job: $1. For a name or a text use search: git grep -n '$1'. The owner's decisions: python3 tool/brief.py" >&2; exit 2 ;;
esac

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
    work=$(mktemp -d)
    python3 "$root/tool/cycles.py" --files >"$work/cycles"
    set -- "$@" --cycles "$work/cycles"
  fi
  "${cli[@]}" audit "$root" "$audits" "$@"
  exit
fi

# --tests: a map of the files as they are now, in a folder of its own, so calls at the same time never meet.
work=$(mktemp -d)
mkdir -p "$work/.anthorum" "$work/_system/derived/repo-map@1"
printf '{"version":5}' >"$work/.anthorum/settings.json"
head=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)
"${cli[@]}" repo-map "$root" --repo local/checkout --commit "$head" \
  --out "$work/_system/derived/repo-map@1/local__checkout.json" >/dev/null 2>&1 ||
  { echo "explore: repo map build failed" >&2; exit 1; }

# Paths given from another folder are made absolute before the cd.
args=()
shift
for f in "$@"; do
  case "$f" in
    /*) ;;
    *) [ ! -e "$f" ] || f="$(cd "$(dirname "$f")" && pwd)/$(basename "$f")" ;;
  esac
  args+=("$f")
done
cd "$root"
"${cli[@]}" explore "$work" --tests ${args[@]+"${args[@]}"}
