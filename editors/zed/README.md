# Anthorum for Zed

Typst errors as you type, completion, help on hover and go to definition in any `.typ` file. In a vault of [Anthorum](https://anthorum.org) also links between notes, backlinks, and quick fixes for dead links.

1. Install the extension **Typst**: it brings the language and its colours.
2. Install **Anthorum**.
3. The Typst extension also starts another server, and then every error shows twice. To use only this one, add to your settings:

```json
{ "languages": { "Typst": { "language_servers": ["anthorum", "!tinymist"] } } }
```

The `anthorum` command on your `PATH` is used; without one the extension downloads it from [its releases on GitHub](https://github.com/anthorum/anthorum/releases) and keeps it up to date (macOS with Apple silicon, Linux x64, Windows).

[The full guide](https://github.com/anthorum/anthorum/blob/main/docs/editors.md) has the live preview, the PDF export and the settings. MIT licence.
