# Anthorum for VS Code

Typst as you type, in any `.typ` file:

- errors and warnings with Typst's hints
- completion, help on hover, go to definition
- **Anthorum: Live Preview** in the browser; a click on the page moves the cursor
- **Anthorum: Export PDF**
- colours for Typst

In a vault of [Anthorum](https://anthorum.org), a journal in Typst files, also:

- `[[` offers your notes; links open, hover shows the linked note, References shows the backlinks
- dead links are marked and repaired with a quick fix
- **Anthorum: Open Today's Page**, **New Note**, **Repair Dead Links in This Note**

## Start

Open a `.typ` file. When the Anthorum server is not on your computer, the extension offers to download it from [its releases on GitHub](https://github.com/anthorum/anthorum/releases) and looks once a day for a newer one. There are downloads for macOS (Apple silicon), Linux (x64) and Windows. If you have the `anthorum` command already, that one is used and nothing is downloaded.

Everything runs on your computer. Nothing you write is sent anywhere; Typst packages that a file imports are downloaded from Typst Universe.

## Settings

| Setting | What it does |
|---|---|
| `anthorum.server.path` | The `anthorum` command to use |
| `anthorum.server.syntaxOnly` | Links between notes only: saves memory and battery |
| `anthorum.server.offline` | Never download Typst packages |

Another Typst extension shows every error and completion a second time: switch one of the two off.

[The full guide](https://github.com/anthorum/anthorum/blob/main/docs/editors.md) · [Report a fault](https://github.com/anthorum/anthorum/issues) · MIT licence
