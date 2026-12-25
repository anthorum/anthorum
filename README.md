# Anthorum

Anthorum is a local-first, Typst-first journal and research workspace for Android, macOS, Windows (a single self-updating `.exe`) and Linux. Android vaults live in app storage or a user-selected folder with persisted Storage Access Framework permission; optional sync uses Nextcloud or any WebDAV server. Notes, projects, articles, tasks, dates, citations, attachments, and reports remain ordinary `.typ` files. Whole Logseq and Obsidian vaults can be migrated in-app (Settings > Maintenance > Import vault): pages, journals, tasks, wikilinks, and assets convert into native Anthorum notes. JSON carries settings, sync state, conflict records, diagnostics, rebuildable indexes, and durable revision envelopes in `_system/revisions`. Private SQLite stores note projections, revisions, annotations, and search data; successful note-file writes survive projection failures (see [save recovery](USER_MANUAL.md#backup-and-troubleshooting)). An iOS host is included for iPad testing; iOS is not yet a release platform.

Anthorum was called TyLog until version 0.41. It has a new app ID, so install it by hand once: on desktop it takes over TyLog's local data on first start (quit TyLog first); on phones it installs beside TyLog, so sync TyLog, then open the same vault folder in Anthorum and sign in to Nextcloud again. Vaults and notes are unchanged, and notes still use the `tylog` Typst package.

Website: [anthorum.org](https://anthorum.org) (landing page, blog, roadmap; source in `site/`, see [docs/website.md](docs/website.md)).

Anthorum is also a small ecosystem: a versioned Typst package defines semantics,
`anthorum_core` provides Flutter-independent indexing and validation, the
repository CLI supports headless vault work, and the Flutter app supplies the
interactive workspace. The shared metadata contract is
[Anthorum Format v1](spec/tylog-format-v1.md); the complete boundary and
compatibility guide is [Anthorum ecosystem](docs/tylog-ecosystem.md).

Mac index donor: `tool/launchd/org.anthorum.indexer.plist.template (render with tool/launchd/install.sh)` runs the existing CLI on `~/Documents/Anthorum/Vault`, watches daily/notes/articles/screenshots, and checks every 15 minutes (120-second throttle).

## Install

Download from [GitHub Releases](https://github.com/anthorum/anthorum/releases). Each tagged release ships:

- **Android:** `anthorum-android.apk`. Sideload it; if Play Protect warns, choose install anyway.
- **macOS:** `Anthorum-macos.zip` (checksum in `Anthorum-macos.zip.sha256`). The app is ad-hoc signed: open it the first time with right-click → Open, or run `xattr -dr com.apple.quarantine /Applications/Anthorum.app`. `Anthorum-macos-symbols.zip` holds the debug symbols for reading crash reports ([docs/crash-symbols.md](docs/crash-symbols.md)).
- **Linux:** `Anthorum-x86_64.AppImage` or `Anthorum-linux-x64.tar.gz` (x86-64; needs glibc 2.35 or newer: Ubuntu 22.04, Debian 12, MX Linux 23 and later). Make the AppImage executable and run it. Linux does not update itself: install the new release over the old one. Android checks GitHub about once a day and offers the update (one tap on Android's install prompt; off in Settings > About).
- **Windows:** `Anthorum-windows.exe`.
- **iOS:** `Anthorum-ios-unsigned.zip` is an unsigned build for development, not an installable release.
- **iPad on iPadOS 15** (e.g. iPad mini 4): `Anthorum-ios15-unsigned.ipa`, built with Xcode 16.4 because Xcode 27 cannot deploy below iOS 17. Install it with a free Apple ID through Sideloadly; it sits next to any older Anthorum as "Anthorum 15" and must be reinstalled every 7 days ([docs/ios-legacy.md](docs/ios-legacy.md)).

## Features

- Typed tasks: TODO / [] / /todo, status and priority commands, typed dates in English, Russian and Portuguese, repeats and editable chips.
- Doing runs the timer; the Agenda, Tasks, Journal, Calendar, Search and saved queries share one task row.
- Image blocks with size, alignment and move controls; crop saves a new asset and keeps the original.
- Optional offline semantic search uses an explicitly downloaded model; generated answers are outside the app.
- The Journal opens on today's page, ready to write, with the older days as rows below; a day opens in place, its events behind a collapsed Agenda line.
- Nextcloud or any WebDAV server; upload confirmation and complete-listing checks; local sync safety copies in `.anthorum/undo`, kept 30 days and excluded from sync.
- Logseq-style folding of bullets and collapsible images, kept per device.
- Search opens notes at the match with a brief highlight.
- AI servers: local first (Ollama, Unsloth Studio, LM Studio), optional cloud presets (OpenAI, Claude, Gemini, Mistral, OpenRouter) with keys in secure storage.

The current version is declared in `pubspec.yaml`; changes per release are in the [changelog](CHANGELOG.md).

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
icon. Settings > General > **Start at login** starts it there at login, with no window.

On phones, Settings > General > **Battery mode** (Automatic by default: with the power
saver on, or at 20% or less unplugged; or Always, Never) makes the app's checks
lighter: the index reads changed notes from their text without compiling them
(they are compiled once battery mode ends), the split preview waits 2 s after
typing instead of 0.4 s, and semantic search catches up later.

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

The complete release gates are:

```sh
make verify
```

Linux is built and published on release tags, like the other platforms.

## License

Anthorum is free and open source under the [GNU AGPL-3.0](LICENSE). The Typst packages (`typst/anthorum`, `typst/tylog`, `typst/packages/anthorum-diagram`) are under the MIT License, and `packages/typst_flutter` keeps its own Apache-2.0 licence.

## Documentation

- [User handbook](USER_MANUAL.md)
- [Using the Amadora news bot from Anthorum](docs/news-bot-guide.md)
- [Anthorum ecosystem and CLI](docs/tylog-ecosystem.md)
- [How Anthorum learns and repairs](docs/learning-and-repair.md)
- [Anthorum Format v1](spec/tylog-format-v1.md)
- [Typst package](typst/anthorum/README.md)
- [Anthorum in your editor (`anthorum lsp`)](docs/editors.md)
- [Where Anthorum keeps files outside the vault](docs/app-folders.md)
- [CLI vs Tinymist: comparison and plan](docs/research/2026-12-15-tinymist-comparison.md)
- [Name and logo (brand note)](docs/brand/name-and-logo.md)
- [Comparison with InkyCap, Logseq, Obsidian, Zettlr and article drafts](docs/research/2026-12-15-pkm-comparison.md)
- [Website anthorum.org: blog, roadmap, publishing](docs/website.md)
- [Google Play: the bundle, what it leaves out, uploading](docs/google-play.md)
- [Changelog](CHANGELOG.md)
- [Activity plan (live tracker)](docs/plans/activity-plan.md)
- [Start here for agents](AGENTS.md)
- [Account handoff 2026-12-13 (history)](docs/plans/2026-12-13-account-handoff.md)

Vault generation remains `5`. Existing v5 vaults open without note rewrites,
and their stable `/_system/tylog.typ` import continues to work. Anthorum does not
automatically migrate pre-v5 vaults; back one up and initialize a clean v5
vault instead.
