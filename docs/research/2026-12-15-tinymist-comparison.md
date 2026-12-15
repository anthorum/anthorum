# TyLog CLI vs Tinymist (2026-12-15)

Andre: "there's only one option, Tinymist, to use Typst with console and IDE;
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

"tylog" is the CLI after this change (`tylog lsp`, PR "tylog lsp").

| Area | Tinymist | tylog today | Plan |
|---|---|---|---|
| Typst completion (functions, params, packages) | yes | yes (engine, typst-ide) | |
| Signature help, inlay hints, semantic tokens | yes | no | semantic tokens LSP.8; the rest later |
| Compile errors as you type | yes | yes (engine) | |
| Outline (headings) | yes | yes | |
| Go to definition / references of Typst symbols | yes | definition yes; references, rename LSP.9 | |
| Formatting (typstyle) | yes | no | LSP.8 |
| Live preview in browser | yes | yes, `tylog preview` and `tylog.preview` with click-to-source | |
| Preview in the terminal | no | text, `tylog show` | images LSP.6 |
| Export PDF/SVG/PNG/HTML | yes | PDF, `tylog export` (needs `typst`) | LSP.7 |
| Lint, test, coverage, profiling | yes | no | not planned |
| **Note links: go to note, backlinks** | no | **yes** | |
| **Dead and ambiguous links as diagnostics** | no | **yes** | |
| **Link completion (`[[` to a ref-note)** | no | **yes** | |
| **Hover preview of the linked note** | no | **yes** | |
| **Find a note by title or alias** | no (file symbols only) | **yes** | |
| Rename a note, update every link | no | no | LSP.9 |
| Create the missing note from a dead link | no | no | LSP.9 |
| Tasks, dates, tags, people | no | in the app, MCP, CLI | LSP.10 |
| Vault health, heal, dedupe | no | yes (CLI) | as code actions later |
| AI agents: MCP server for the vault | no | yes, `tylog mcp` | LSP.12: also for plain Typst projects |
| Agent memory: verified facts, recall, repo map | no | yes, `tylog facts`, `recall`, `repo-map` | LSP.13: in the editor |
| Editors | 6 packages | Helix, Neovim, Emacs config | LSP.11 (VS Code, Zed) |

## Position

Andre (13:07): "we should not embed tinymist inside, we should have our own
and better". So TyLog builds its own Typst language support. It does not
wrap, proxy or ship Tinymist.

- The language work is not started from zero: the official Typst crates
  (Apache-2.0, the same ones typst.app uses) give the compiler
  (`typst` 0.15, already linked by `packages/typst_flutter/rust`), the parser
  (`typst-syntax`), and IDE analysis (`typst-ide`: autocomplete, tooltips,
  definitions, jump between source and output). Tinymist is built on the
  same crates; what makes it big is years of extra analysis on top.
- Our engine is a small Rust program, `tylog-engine`, beside the Dart CLI.
  `tylog lsp` stays the one server an editor talks to: the vault layer is
  Dart (done), Typst questions go to the engine. `tylog export` then needs
  no separate `typst` install.
- Where we are better: the vault (links, backlinks, people, tasks, daily
  pages), AI agents (`tylog mcp`, agent memory: Andre 12:47 "we have agent
  memory and mcp, so it could be better options to become prime typst
  cli"), and the terminal (`tylog show`, preview images in the terminal).
  Tinymist has none of these.
- Where we will be behind for a while: deep type analysis (inlay hints,
  signature help with inferred types, lint, test, coverage). Those come last.

## Steps

Phase 1, vault layer (done in PR 146)
- [x] LSP.1 `tylog lsp`: links, backlinks, hover, dead links, completion,
  outline, workspace symbols, document links; docs/editors.md

Phase 2, the engine: Typst inside `tylog lsp`
- [x] LSP.2 `tylog-engine` (Rust, typst 0.15 + typst-kit for fonts and
  packages): compile a file, return errors and warnings; `tylog lsp` shows
  them as you type (debounced) and `tylog export` uses it
- [x] LSP.3 completion, hover and go to definition for Typst code via
  `typst-ide`, merged with the vault answers
- [x] LSP.4 CLI downloads ship the engine next to `tylog` (macOS, Linux,
  Windows)

Phase 3, preview and output
- [x] LSP.5 `tylog preview`: live SVG pages in the browser, click a page to
  jump to the source and back (`typst-ide` jump)
- [ ] LSP.6 preview in the terminal: pages as images (kitty / sixel), text
  view (`tylog show`) where images are not supported
- [ ] LSP.7 export PDF, PNG, SVG, HTML from the engine and an Export code lens

Phase 4, editing
- [ ] LSP.8 formatting (decide: typstyle-core library first, or our own
  formatter tuned for notes), folding, semantic highlighting from
  `typst-syntax`
- [ ] LSP.9 rename: notes (every link updated) and Typst symbols; "create
  note" code action on a dead link
- [ ] LSP.10 tags, tasks and dates: completion, validation diagnostics, a
  date hover shows that day

Phase 5, editors, agents, release
- [ ] LSP.11 VS Code and Zed extensions
- [ ] LSP.12 `tylog mcp` on any Typst project (outline, find, compile errors,
  edit a section) for AI agents
- [ ] LSP.13 agent memory in the editor: facts and decisions citing a note as
  hover and code lens, `recall` as a command
- [ ] LSP.14 Typst Forum post and awesome-typst entry once phases 2 and 3 land

Practices worth copying, also for the app's self-healing: [2026-12-15-tinymist-practices.md](2026-12-15-tinymist-practices.md) (LSP.15 to LSP.20, HEAL.1 to HEAL.3).

Sources: [Tinymist README](https://github.com/Myriad-Dreamin/tinymist),
[docs](https://myriad-dreamin.github.io/tinymist/),
[Obsidian plugin thread](https://forum.obsidian.md/t/plugin-tinymist-a-proper-typst-writing-environment-for-obsidian/119110).
