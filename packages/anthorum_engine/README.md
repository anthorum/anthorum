# anthorum-engine

Anthorum's own Typst engine, used by `anthorum lsp` (docs/editors.md). Rust, on the
official Typst crates: `typst` (compile), `typst-ide` (completion, hover,
definitions), `typst-kit` (fonts, packages), `typst-pdf` (export), `typst-svg` (preview).

It talks JSON lines on stdin/stdout; the protocol is at the top of
`src/main.rs`. Positions are LSP positions (zero-based lines, UTF-16 columns).
Editor buffers sent with `open` win over files on disk.

```sh
cargo test                      # engine tests
cargo build --release           # target/release/anthorum-engine
```
