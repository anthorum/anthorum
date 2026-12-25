# Anthorum CLI vs Tinymist (2026-12-15)

A dated comparison. What has changed since is marked in the table; Tinymist itself was not checked again.

The owner: "there's only one option, Tinymist, to use Typst with console and IDE;
maybe we could become a good alternative? Compare what we have and what
Tinymist has. Let's build a strong competitor."

## What Tinymist is

[Tinymist](https://github.com/Myriad-Dreamin/tinymist) (Apache-2.0, Rust,
versions track Typst: 0.15.x for Typst 0.15) is the Typst language service:
a language server, a preview server and a CLI, with editor packages for
VS Code, Neovim, Emacs, Sublime Text, Helix and Zed. Since 2026 there is also
an Obsidian plugin built on it. It links the Typst compiler crates, so it
understands the language itself.

## Feature table

| Area | Tinymist | anthorum today | Plan |
|---|---|---|---|
| Typst completion (functions, params, packages) | yes | yes (engine, typst-ide) | |
| Signature help, inlay hints, semantic tokens | yes | no | semantic tokens LSP.8; the rest later |
| Compile errors as you type | yes | yes (engine) | |
| Outline (headings) | yes | yes | |
| Go to definition / references of Typst symbols | yes | definition yes; references, rename LSP.9 | |
| Formatting (typstyle) | yes | no | LSP.8 |
| Live preview in browser | yes | yes, `anthorum preview` and `anthorum.preview` with click-to-source | |
| Preview in the terminal | no | text, `anthorum show` | images LSP.6 |
| Export PDF/SVG/PNG/HTML | yes | PDF, `anthorum export` (needs `typst`) | LSP.7 |
| Lint, test, coverage, profiling | yes | no | not planned |
| **Note links: go to note, backlinks** | no | **yes** | |
| **Dead and ambiguous links as diagnostics** | no | **yes** | |
| **Link completion (`[[` to a ref-note)** | no | **yes** | |
| **Hover preview of the linked note** | no | **yes** | |
| **Find a note by title or alias** | no (file symbols only) | **yes** | |
| Rename a note, update every link | no | no | LSP.9 |
| Create the missing note from a dead link | no | yes, as a quick fix (since then) | |
| Tasks, dates, tags, people | no | in the app, MCP, CLI | LSP.10 |
| Vault health, heal, dedupe | no | yes (CLI) | as code actions later |
| AI agents: MCP server for the vault | no | yes, `anthorum mcp` | LSP.12: also for plain Typst projects |
| Agent memory: verified facts, recall, repo map | no | yes, `anthorum facts`, `recall`, `repo-map` | LSP.13: in the editor |
| Editors | 6 packages | Helix, Neovim, Emacs config | LSP.11 (VS Code, Zed) |

## Position

The owner (13:07): "we should not embed tinymist inside, we should have our own
and better". So Anthorum builds its own Typst language support. It does not
wrap, proxy or ship Tinymist.

- The language work is not started from zero: the official Typst crates
  (Apache-2.0, the same ones typst.app uses) give the compiler
  (`typst` 0.15, already linked by `packages/typst_flutter/rust`), the parser
  (`typst-syntax`), and IDE analysis (`typst-ide`: autocomplete, tooltips,
  definitions, jump between source and output). Tinymist is built on the
  same crates; what makes it big is years of extra analysis on top.
- Our engine is a small Rust program, `anthorum-engine`, beside the Dart CLI.
  `anthorum lsp` stays the one server an editor talks to: the vault layer is
  Dart (done), Typst questions go to the engine. `anthorum export` then needs
  no separate `typst` install.
- Where we are better: the vault (links, backlinks, people, tasks, daily
  pages), AI agents (`anthorum mcp`, agent memory: The owner 12:47 "we have agent
  memory and mcp, so it could be better options to become prime typst
  cli"), and the terminal (`anthorum show`, preview images in the terminal).
  Tinymist has none of these.
- Where we will be behind for a while: deep type analysis (inlay hints,
  signature help with inferred types, lint, test, coverage). Those come last.

## Steps

The vault layer, the engine and the live preview are built (LSP.1 to LSP.5). What is
left is in the [tracker](../plans/activity-plan.md) under LSP.6 to LSP.14; this page
keeps no list of its own.

Practices worth copying, also for the app's self-healing: LSP.15 to LSP.20 and HEAL.1 to HEAL.3 in the tracker.

Sources: [Tinymist README](https://github.com/Myriad-Dreamin/tinymist),
[docs](https://myriad-dreamin.github.io/tinymist/),
[Obsidian plugin thread](https://forum.obsidian.md/t/plugin-tinymist-a-proper-typst-writing-environment-for-obsidian/119110).
