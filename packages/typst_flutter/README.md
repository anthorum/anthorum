# typst_flutter (Anthorum's copy)

Typst inside the app: compile a text, show its pages, make a PDF. Also in this library: the Markdown and vault import, embeddings for semantic search, and the tunnel between paired devices. What differs from the original package is in [FORK.md](FORK.md).

## Build

From the root of the repository:

```
./tool/setup_typst_native.sh
```

It needs Rust and writes the libraries to `packages/typst_flutter/.typst_flutter_prebuilt/`. The library that upstream offers for download does not work with this copy: the app stops at the start with "Content hash Dart vs Rust out of sync". `tool/assert_source_built.sh` checks before a release that the libraries were built here.

Set `ANTHORUM_SKIP_SOURCE_BUILD=1` for a job that only analyses and runs Dart tests.

After a change in `rust/src/api/`, generate the bridge again (`flutter_rust_bridge_codegen generate`, the version pinned in `pubspec.yaml`) and build.

## Use

```dart
final compiler = await TypstCompiler.create();
try {
  final document = await compiler.compile(source: '= Hello');
  try {
    final pdf = await document.exportPdf();
    final page = await document.renderSvg(0);
  } finally {
    document.dispose();
  }
} finally {
  compiler.dispose();
}
```

- `create` loads the library once. Make one compiler and keep it.
- `compile` throws `TypstCompileException`; its `diagnostics` say where.
- Dispose each document when a newer one replaces it, and each compiler at the end. They hold memory outside Dart. After `dispose` a document throws `StateError`.
- Files a text needs go in `files`, by the exact path written in the text. Files that every compile needs go once to `setBaseFiles`, which sends them in parts of 48 MB. A single larger file is still sent whole, and can be too much for a phone.
- `takeRequestedFiles` names the files the last compile asked for, so the app loads only those.
- `TypstDocumentViewer` and `TypstView` show pages as widgets.

## Cargo features

| Feature | Default | Adds |
|---|---|---|
| `p2p` | on | Sync between paired devices ([guide](../../docs/dev/p2p.md)) |
| `p2p-harness` | off | A transfer for measurements; never in a release |

Embeddings run on Macs with Apple silicon and on 64-bit Android phones. Elsewhere the call returns an error.

## Licence

Apache 2.0, as the original (`LICENSE`).
