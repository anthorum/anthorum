# Anthorum in your editor (`anthorum lsp`)

`anthorum lsp` is a language server for Anthorum vaults. It knows the notes around
the file you edit, which a Typst language server cannot:

| Feature | What you get |
|---|---|
| Go to definition | On `#anthorum.ref-note("…")`, jump to the note (by id, alias, title or file name) |
| References | On a link: every note that links to the same target. Anywhere else: the backlinks of the current note |
| Hover | Title, kind, backlink count and the first lines of the linked note |
| Diagnostics | Dead links (warning) and links that match more than one note (information), checked as you type. Notes made, changed, moved or deleted outside the editor count at once in an editor that watches files, else at the next save |
| Quick fixes | On a dead link, the vault's self-healing fixes (the same as `anthorum heal` and the app's Fix): fix the letter case, link to the renamed note, create the missing note, and more |
| Completion | Inside `ref-note("` the note ids; after `[[` a full `#anthorum.ref-note("id")[Title]` link |
| Outline | Headings as a nested outline (code samples skipped) |
| Workspace symbols | Find a note by title, id or alias |
| Document links | Every resolved link is clickable |

It reads source only (no Typst compile), so it starts at once on large vaults.
The vault root is the nearest folder above the workspace with
`.anthorum/settings.json` (`.tylog/settings.json` in a vault no new version has opened yet) or `_system/tylog.typ`.

With Anthorum's own Typst engine, `anthorum-engine`, installed beside `anthorum`,
the same server also does the Typst language:

| Feature | What you get |
|---|---|
| Compile errors and warnings | As you type (after a short pause), with Typst's hints, in any `.typ` file |
| Completion | Functions, parameters, fields, symbols, labels, fonts, packages, file paths, as snippets |
| Hover | Docs of functions and parameters, values of variables |
| Go to definition | Into imported files and packages |

The engine is a small Rust program on the official Typst crates (Typst
0.15); it reads packages from the local cache and downloads `@preview`
ones on first use. `anthorum lsp` finds it through `ANTHORUM_ENGINE`, then next to
the `anthorum` executable, then on the `PATH`; without it the vault features
still work. The CLI downloads (macOS arm64, Linux x64, Windows x64) ship
it next to `anthorum`; keep the two files together. To build it yourself:

```sh
cargo build --release --manifest-path packages/anthorum_engine/Cargo.toml
cp packages/anthorum_engine/target/release/anthorum-engine "$(dirname "$(command -v anthorum)")/"
```

Why we build our own and what comes next:
[research/2026-12-15-tinymist-comparison.md](research/2026-12-15-tinymist-comparison.md).

For VS Code and Zed there is an extension that also downloads the server. For
the other editors install the CLI first (download from the release, see
[mcp.md](mcp.md)) and check that `anthorum` is on your `PATH`.

## VS Code

The extension (`editors/vscode`) works in VS Code and in the editors made from
it (Cursor, VSCodium, Windsurf). Until it is in their stores: download
`anthorum-vscode.vsix` from [the last release](https://github.com/anthorum/anthorum/releases)
(from the one after 0.54.0 on) and open it with Extensions > `...` > Install from VSIX.

Open a `.typ` file. The extension takes the first server it finds: the setting
`anthorum.server.path`, the `anthorum` on your `PATH`, the app's command in
`~/.local/bin`. Without one it offers to download the last release from GitHub,
checks its SHA-256 sum, and looks once a day for a newer one.

The commands below are in the command palette under **Anthorum**, and Live
Preview is a button at the top right of the page. Today's Page, New Note and
Repair Dead Links show only in a vault. Settings:
`anthorum.server.syntaxOnly` and `anthorum.server.offline` are `--syntax-only`
and `--offline`.

Another Typst extension, such as Tinymist, shows every error and completion a
second time: switch one of the two off for the folder.

## Zed

The extension (`editors/zed`) adds the server to the language of the extension
**Typst**, so install that one too. Until ours is in Zed's list: `zed:
extensions` > Install Dev Extension > the folder `editors/zed` (needs Rust from
rustup). It uses the `anthorum` on your `PATH` or downloads the last release.

The Typst extension starts another server as well. To use only ours, in
`settings.json`:

```json
{
  "languages": { "Typst": { "language_servers": ["anthorum", "!tinymist"] } },
  "lsp": { "anthorum": { "binary": { "path": "/path/to/anthorum", "arguments": ["lsp", "--offline"] } } }
}
```

The `lsp` part is only for a server of your own or for other flags. Zed has no
palette entries for a server's commands. For the preview add a task (`zed: open
tasks`) and run it with `task: spawn`:

```json
[{ "label": "Typst preview", "command": "anthorum", "args": ["preview", "$ZED_FILE"] }]
```

This needs `anthorum` on your `PATH`.

## Live preview

`anthorum preview notes/today.typ` opens the file in your browser and redraws it
when a file in the project changes; a broken edit keeps the last good pages
and shows the error on top. Click a word on a page and the terminal prints
its place in the source (`path:line:column`). `--port N` picks the port,
`--no-open` only prints the address.

When Typst stops, or gives no answer for two minutes, the last good pages stay
and a red bar says so.

From the editor, run the `anthorum.preview` command (VS Code: the button at the
top right): the preview follows what
you type (no save needed) and a click on a page moves the editor's cursor to
that place in the source.

- Helix: `:lsp-workspace-command anthorum.preview`
- Neovim: `:lua vim.lsp.buf.execute_command({ command = 'anthorum.preview', arguments = { vim.uri_from_bufnr(0) } })`
- Emacs (lsp-mode): `M-x lsp-execute-command` and pick `anthorum.preview`

Both need `anthorum-engine`.

## Commands

In VS Code they are in the command palette. Elsewhere run them the same way as
`anthorum.preview` (Helix `:lsp-workspace-command`,
Neovim `vim.lsp.buf.execute_command`, Emacs `lsp-execute-command`). They have
the same names as the app's short commands.

| Command | Arguments | What it does |
|---|---|---|
| `anthorum.today` | none | Opens today's daily page (`daily/YYYY/MM/YYYY-MM-DD.typ`), starting it when it is new. |
| `anthorum.newNote` | title (optional) | Starts a note in `notes/` with a new id and opens it. |
| `anthorum.heal` | file URI (optional) | Applies every sure fix for the file's dead links at once; the editor makes the change, so you can undo it. |
| `anthorum.export` | file URI (optional) | Writes the PDF next to the file (needs `anthorum-engine`). |
| `anthorum.preview` | file URI (optional) | Live preview in the browser (above). |

Without a file argument a command uses the file you opened last. An existing
page is never overwritten.

## Packages offline

`#import "@preview/name:version"` (or `@local/...`) is found, in order:

1. in the vault's `_system/packages/<name>/<version>/`, the folder the app
   already vendors packages into (the namespace is ignored, as in the app);
2. in `anthorum-engine --package-path <dir>` folders (`<namespace>/<name>/<version>`
   inside, the layout of Typst's own package folders);
3. in Typst's data and cache package folders;
4. downloaded from Typst Universe into the cache, unless offline.

`anthorum lsp --offline` and `anthorum preview <file> --offline` (engine flag
`--offline`) never download: a missing package is reported as an error that
says so. Put a package in `_system/packages` to have it on every device the
vault syncs to, with no network.

## Weak machines and fonts

- `anthorum lsp --syntax-only` does not start the engine: no compiles, a few MB
  of memory instead of hundreds, for old laptops or work on battery. Vault
  features (links, backlinks, quick fixes, outline) stay; Typst errors,
  completion and preview go.
- The engine uses fonts from `--font-path` folders first, then the vault's
  `_system/fonts`, then Typst's embedded fonts, then the system's.
  `anthorum-engine --no-system-fonts` leaves the system's out, so output is the
  same on every machine (the engine's own tests run that way).

## Helix

`~/.config/helix/languages.toml`:

```toml
[language-server.anthorum]
command = "anthorum"
args = ["lsp"]

[[language]]
name = "typst"
language-servers = ["anthorum"]  # add another Typst server here if you use one
```

## Neovim (0.11 or newer)

```lua
vim.lsp.config('anthorum', {
  cmd = { 'anthorum', 'lsp' },
  filetypes = { 'typst' },
  root_markers = { '.anthorum', '.tylog', '_system' },
})
vim.lsp.enable('anthorum')
```

## Emacs (lsp-mode)

```elisp
(with-eval-after-load 'lsp-mode
  (lsp-register-client
   (make-lsp-client :new-connection (lsp-stdio-connection '("anthorum" "lsp"))
                    :activation-fn (lsp-activate-on "typst")
                    :add-on? t
                    :server-id 'anthorum)))
```
