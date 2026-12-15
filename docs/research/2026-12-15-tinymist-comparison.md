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
| Typst completion (functions, params, packages) | yes | no | via Tinymist (LSP.5) |
| Signature help, inlay hints, semantic tokens | yes | no | via Tinymist (LSP.5) |
| Compile errors as you type | yes | no | LSP.4 (`typst` / bundled engine) |
| Outline (headings) | yes | yes | |
| Go to definition / references of Typst symbols | yes | no | via Tinymist (LSP.5) |
| Formatting (typstyle) | yes | no | via Tinymist (LSP.5) |
| Live preview in browser | yes | no | LSP.7 |
| Preview in the terminal | no | yes, `tylog show` | |
| Export PDF/SVG/PNG/HTML | yes | PDF, `tylog export` | |
| Lint, test, coverage, profiling | yes | no | not planned |
| **Note links: go to note, backlinks** | no | **yes** | |
| **Dead and ambiguous links as diagnostics** | no | **yes** | |
| **Link completion (`[[` to a ref-note)** | no | **yes** | |
| **Hover preview of the linked note** | no | **yes** | |
| **Find a note by title or alias** | no (file symbols only) | **yes** | |
| Rename a note, update every link | no | no | LSP.2 |
| Create the missing note from a dead link | no | no | LSP.2 |
| Tasks, dates, tags, people | no | in the app, MCP, CLI | LSP.3 |
| Vault health, heal, dedupe | no | yes (CLI) | as code actions later |
| AI agents: MCP server for the vault | no | yes, `tylog mcp` | LSP.9: also for plain Typst projects |
| Agent memory: verified facts, recall, repo map | no | yes, `tylog facts`, `recall`, `repo-map` | LSP.10: in the editor |
| Editors | 6 packages | Helix, Neovim, Emacs config | LSP.6 (VS Code, Zed) |

## Where we can and cannot win

- Rebuilding Tinymist's Typst analysis (`tinymist-query`) would take years.
  Our Rust crate (`packages/typst_flutter/rust`) already links Typst 0.15, so
  compile errors and export are close, but type-aware completion is not.
- Tinymist treats each file as a document. It has no idea of a vault: links
  between notes, backlinks, people, tasks, daily pages. That is TyLog's
  ground, and nobody else offers it in an editor for Typst.
- So: own the knowledge layer first and run beside Tinymist (works today in
  Helix, Neovim, Emacs). Then make `tylog lsp` the one server an editor needs
  by starting Tinymist behind it and merging the answers (LSP.5). Tinymist is
  Apache-2.0, which may be shipped inside an AGPL program.
- Andre (12:47): "we have agent memory and MCP, so it could be better
  options to become prime Typst CLI". Tinymist has no AI-agent side at all.
  `tylog mcp`, `facts`/`recall` and `repo-map` let Claude Code, Codex or a
  local model read, search and safely edit Typst, and remember decisions
  across sessions. Bringing those to any Typst project (not only vaults) is
  the second thing nobody else offers.
- A user who installs one thing gets Typst language support *and* a
  knowledge base: that is the "strong competitor" position, not a clone.

## Steps

- [x] LSP.1 `tylog lsp`: links, backlinks, hover, dead links, completion,
  outline, workspace symbols, document links; docs/editors.md
- [ ] LSP.2 rename a note updates every link; code action "create note" on a
  dead link
- [ ] LSP.3 tags, tasks and dates: tag completion, task status/priority
  diagnostics from `validation.dart`, hover on a date shows that day
- [ ] LSP.4 compile diagnostics on save (`typst compile`, later the bundled
  engine) and an Export code lens
- [ ] LSP.5 `tylog lsp --with-tinymist`: start Tinymist behind tylog, forward
  Typst requests, merge results (one server for VS Code and Zed users)
- [ ] LSP.6 VS Code and Zed extensions
- [ ] LSP.7 live preview (`tylog preview`, SVG pages in the browser)
- [ ] LSP.9 `tylog mcp` on any Typst project: outline, find, compile errors,
  edit a section, so AI agents get Typst tools without a vault
- [ ] LSP.10 agent memory in the editor: facts and decisions that cite a note
  shown as hover and code lens, `recall` as a command
- [ ] LSP.8 Typst Forum post and awesome-typst entry once LSP.2 to LSP.5 land

Sources: [Tinymist README](https://github.com/Myriad-Dreamin/tinymist),
[docs](https://myriad-dreamin.github.io/tinymist/),
[Obsidian plugin thread](https://forum.obsidian.md/t/plugin-tinymist-a-proper-typst-writing-environment-for-obsidian/119110).
