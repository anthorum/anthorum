#!/bin/sh
# The command line tool as every release ships it, on Linux, macOS and Windows
# (Git Bash): `anthorum` (MCP server, `anthorum show`, maintenance), Anthorum's
# own Typst engine for `anthorum lsp` (docs/editors.md), the Typst package, the
# skills and a VERSION file. The app carries the same folder and copies it to
# the Anthorum folder's System/bin (docs/app-folders.md).
#
#   tool/build_cli.sh FOLDER
set -eu
mkdir -p "$1"
out=$(CDPATH= cd -- "$1" && pwd)
cd "$(dirname "$0")/.."
exe=
case "$(uname -s)" in MINGW*|MSYS*) exe=.exe ;; esac

(cd packages/anthorum_core && dart pub get && dart compile exe bin/anthorum.dart -o "$out/anthorum$exe")
cargo build --release --manifest-path packages/anthorum_engine/Cargo.toml
cp "packages/anthorum_engine/target/release/anthorum-engine$exe" "$out/"
if [ -n "$exe" ]; then
  # Explorer thumbnails and preview pane (docs/app-folders.md, File previews).
  cargo build --release --manifest-path tool/windows_shell/Cargo.toml
  cp tool/windows_shell/target/release/anthorum_shell.dll "$out/"
fi
cp -R typst "$out/typst"
cp -R skills "$out/skills"
echo "$(sed -n 's/^version: *//p' pubspec.yaml | tr -d '\r')+$(git rev-parse --short HEAD)" > "$out/VERSION"
