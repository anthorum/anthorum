# Fork notes

This is Anthorum's local fork of `typst_flutter` 2.2.1 (upstream: https://github.com/ajmalbuv/typst_flutter, per `pubspec.yaml`).

The upstream commit this was copied from is not recorded anywhere in the repo, and the code was added in the same commit as the app rewrite (294e05a0), without upstream history. Only the version (2.2.1) is known.

Local changes, from `git log` (high level):

- Rust bridge additions (for example `api/markdown_import.rs`), so the bridge content hash differs from upstream's. The native library must be built from this source; see `tool/setup_typst_native.sh` and `tool/assert_source_built.sh`.
- Unused upstream generality and dependencies removed (`equatable`, `http`).
- Native embeddings (ONNX on Apple-silicon macOS and arm64 Android) and a Windows plugin folder.
- Bundled Libertinus Serif Bold, Italic and BoldItalic fonts in the Typst engine.
- A memory and time limit for drawing a page (`rust/src/limits.rs`), with a copy of `rayon-core` that has one function more (`rust/vendor/rayon-core/ANTHORUM.md`) and one gated Rust feature opened in `.cargo/config.toml`.
- A copy of `iroh-mdns-address-lookup` that looks for paired devices on every network of the device, also a hotspot it shares (`rust/vendor/iroh-mdns-address-lookup/ANTHORUM.md`).
- Flutter 3.50 migration and pinned flutter_rust_bridge 2.12.0.

## Building and using

From the Anthorum repository root run `./tool/setup_typst_native.sh`. It takes
the pinned upstream files as a base, builds this fork from `rust/` and stages
the libraries in `.typst_flutter_prebuilt/`. Do not rely on
`dart run typst_flutter:setup` alone: the upstream library lacks this fork's
bridge and fails to start ("Content hash Dart vs Rust out of sync"). Dispose
compilers and documents when done. The `p2p` Cargo feature is in shipped
builds.
