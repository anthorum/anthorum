# Anthorum

Anthorum is a journal and research notebook that keeps your writing on your own devices. You write today's page, keep notes, tasks, events, people, articles and recordings, and search or graph them. Every note is an ordinary Typst `.typ` file in a folder you choose. It runs on Android, macOS, Windows and Linux, and can sync through Nextcloud, any WebDAV server, or directly between your own devices. No account is needed.

Anthorum was called TyLog until version 0.41. It has a new app ID, so install it by hand once: on desktop it takes over TyLog's local data on first start (quit TyLog first); on phones it installs beside TyLog, so sync TyLog, then open the same vault folder in Anthorum and sign in to Nextcloud again. Vaults and notes are unchanged. New notes call the Typst helper `anthorum`; notes written before 0.49.1 say `tylog`, which still works.

## Install

Download from [GitHub Releases](https://github.com/anthorum/anthorum/releases). Each tagged release ships:

- **Android:** `anthorum-android.apk`. Sideload it; if Play Protect warns, choose install anyway. Anthorum checks GitHub about once a day and offers the update (one tap on Android's install prompt; off in Settings > About).
- **macOS:** `Anthorum-macos.zip` (checksum in `Anthorum-macos.zip.sha256`). The app is ad-hoc signed: open it the first time with right-click → Open, or run `xattr -dr com.apple.quarantine /Applications/Anthorum.app`. `Anthorum-macos-symbols.zip` holds the debug symbols for reading crash reports ([docs/crash-symbols.md](docs/crash-symbols.md)).
- **Linux:** `Anthorum-x86_64.AppImage` or `Anthorum-linux-x64.tar.gz` (x86-64; needs glibc 2.35 or newer: Ubuntu 22.04, Debian 12, MX Linux 23 and later). Make the AppImage executable and run it. Linux does not update itself: install the new release over the old one.
- **Windows:** `Anthorum-windows.exe`.
- **iOS:** `Anthorum-ios-unsigned.zip` is an unsigned build for development, not an installable release. iOS is not yet a release platform.
- **iPad on iPadOS 15** (e.g. iPad mini 4): `Anthorum-ios15-unsigned.ipa`, built with Xcode 16.4 because Xcode 27 cannot deploy below iOS 17. Install it with a free Apple ID through Sideloadly; it sits next to any older Anthorum as "Anthorum 15" and must be reinstalled every 7 days ([docs/ios-legacy.md](docs/ios-legacy.md)).

## Links

- Start here: [User handbook](USER_MANUAL.md) and the website [anthorum.org](https://anthorum.org) (landing page, blog, roadmap; source in `site/`, see [docs/website.md](docs/website.md)).
- [Changelog](CHANGELOG.md) (the current version is declared in `pubspec.yaml`).

## Features

- A journal that opens on today's page, notes, people and places, a calendar, audio notes, screenshots, a graph and task boards (Kanban, Gantt, table, whiteboard).
- Sync directly between paired devices, without a server.
- Extensions, off until you switch them on: books and PDFs, flashcards, family tree, research, digitisation and more.
- Share a selection of notes with other people, or work together in a group space.
- Import a Logseq or Obsidian vault (Settings > Maintenance > Import vault).
- Typed tasks: TODO / [] / /todo, status and priority commands, typed dates in English, Russian and Portuguese, repeats and editable chips.
- Doing runs the timer; the Agenda, Tasks, Journal, Calendar, Search and saved queries share one task row.
- Image blocks with size, alignment and move controls; crop saves a new asset and keeps the original.
- Optional offline semantic search uses an explicitly downloaded model; generated answers are outside the app.
- The Journal opens on today's page, ready to write, with the older days as rows below; a day opens in place, its events behind a collapsed Agenda line.
- Nextcloud or any WebDAV server; upload confirmation and complete-listing checks; local sync safety copies in `.anthorum/undo`, kept 30 days and excluded from sync.
- Logseq-style folding of bullets and collapsible images, kept per device.
- Search opens notes at the match with a brief highlight.
- AI servers: local first (Ollama, Unsloth Studio, LM Studio), optional cloud presets (OpenAI, Claude, Gemini, Mistral, OpenRouter) with keys in secure storage.

## View modes and PDF export

- **Edit:** rich block editing.
- **Read:** reading view with adjustable typography and night mode.
- **Preview:** compiled Typst on one continuous screen-wide page, refitted on resize or rotation.
- **Source:** edit the note's Typst source.
- **Split:** source and output side by side.

PDF export uses Settings > General > **PDF page size**: A4 (default), Letter, A5, or
Legal. This applies to note sharing and report PDFs. Unmodified managed themes
upgrade automatically; a customized `_system/theme.typ` is not overwritten
and keeps its own layout unless adapted to the preview/export inputs.

On macOS, Windows and Linux, closing the window keeps Anthorum running in the
menu bar or tray (sync, vault watcher, AI processing); quit from the tray
icon. On a Linux desktop without a tray (for example GNOME), closing the window
quits. Settings > General > **Start at login** starts it there at login, with no window.

On phones, Settings > General > **Battery mode** (Automatic by default: with the power
saver on, or at 20% or less unplugged; or Always, Never) makes the app's checks
lighter: the index reads changed notes from their text without compiling them
(they are compiled once battery mode ends), the split preview waits 2 s after
typing instead of 0.4 s, and semantic search catches up later.

## How it is built

Android vaults live in app storage or in a folder you pick (Storage Access Framework). Notes, projects, articles, tasks, dates, citations, attachments and reports are `.typ` files. JSON carries settings, sync state, conflict records, diagnostics, rebuildable indexes and revision envelopes in `_system/revisions`. Private SQLite stores note projections, revisions, annotations and search data; a successful note-file write survives a failed projection (see [save recovery](USER_MANUAL.md#backup-and-troubleshooting)).

Anthorum is also a small ecosystem: a versioned Typst package defines semantics,
`anthorum_core` provides Flutter-independent indexing and validation, the
repository CLI supports headless vault work, and the Flutter app is the
interactive workspace. The shared metadata contract is
[Anthorum Format v1](spec/tylog-format-v1.md); the boundary and
compatibility guide is [Anthorum ecosystem](docs/tylog-ecosystem.md).

Mac index donor: `tool/launchd/org.anthorum.indexer.plist.template` (render with `tool/launchd/install.sh`) runs the CLI on `~/Documents/Anthorum/Vault`, watches daily/notes/articles/screenshots, and checks every 15 minutes (120-second throttle). The same job then runs `anthorum heal --apply`.

## Development

macOS deliberately runs without App Sandbox to retain folder access; sandboxing requires persistent security-scoped bookmarks before App Store delivery.

Flutter stable with Dart 3.12 or newer is required. Native compiler setup is explicit and never runs as a build side effect:

```sh
./tool/setup_typst_native.sh
make test
flutter run -d macos
```

macOS builds require macOS 12 or newer. For an Apple Silicon release, run
`./tool/build_macos_arm64.sh` and open
`build/macos/Build/Products/Release/Anthorum.app`. Set `FLUTTER_BIN` if Flutter is
not on your PATH. The standard `flutter build macos --release` also produces a
verified universal `x86_64` + `arm64` bundle under Xcode 27.

For an iPad development run, sign `ios/Runner.xcworkspace` with an Apple development team, then run `flutter run -d <device-id>`. The explicit native setup also prepares the checked local plugin for CocoaPods and Swift Package Manager; no build step downloads the compiler.

A release is checked in GitHub Actions by `.github/workflows/ci.yml` and `integration.yml`. `make verify` is an extra local run on a Mac.

Linux is built and published on release tags, like the other platforms.

## License

Anthorum is free and open source under the [GNU AGPL-3.0](LICENSE). The Typst packages (`typst/anthorum`, `typst/tylog`, `typst/packages/anthorum-diagram`) are under the MIT License, and `packages/typst_flutter` keeps its own Apache-2.0 licence. The Arduino library (`arduino/AnthorumLog`) and the editor extensions (`editors/`) are MIT.

## Documentation

- [Using the Amadora news bot from Anthorum](docs/news-bot-guide.md)
- [Anthorum ecosystem and CLI](docs/tylog-ecosystem.md)
- [How Anthorum learns and repairs](docs/learning-and-repair.md)
- [Anthorum Format v1](spec/tylog-format-v1.md)
- [Typst package](typst/anthorum/README.md)
- [Anthorum in your editor (`anthorum lsp`)](docs/editors.md)
- [Where Anthorum keeps files outside the vault](docs/app-folders.md)
- [A project in its own vault](docs/project-vaults.md)
- [CLI vs Tinymist: comparison and plan](docs/research/2026-12-15-tinymist-comparison.md)
- [Name and logo (brand note)](docs/brand/name-and-logo.md)
- [Comparison with InkyCap, Logseq, Obsidian, Zettlr and article drafts](docs/research/2026-12-15-pkm-comparison.md)
- [Google Play: the bundle, what it leaves out, uploading](docs/google-play.md)
- For developers: [packages](docs/dev/packages.md), [database](docs/dev/database.md), [index and search](docs/dev/search-index.md), [sync between paired devices](docs/dev/p2p.md), [tools and environment variables](docs/dev/tools.md), [tests](docs/dev/testing.md)
- [Activity plan (live tracker)](docs/plans/activity-plan.md)
- [Start here for agents](AGENTS.md)
- [What is in `docs/`](docs/README.md)

Vault generation remains `5`. Existing v5 vaults open without note rewrites,
and their stable `/_system/tylog.typ` import continues to work. Anthorum does not
automatically migrate pre-v5 vaults; back one up and initialize a clean v5
vault instead.
