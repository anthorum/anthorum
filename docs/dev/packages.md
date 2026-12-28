# The packages in this repository

| Package | For | Uses Flutter |
|---|---|---|
| `anthorum_core` | Everything about a vault: files, index, search, tasks, tables, boards, sync rules, the command line and the MCP server | no |
| `anthorum_ui` | What the app and its extensions draw with: the design system (`ds/`), lists and tables (`table/`), the graph and the tree of sizes, the picture viewer, icons, error texts, the app log; also the network limits, the GitHub client, the key storage and the Anthorum folder | yes |
| `anthorum_digitisation`, `anthorum_news`, `anthorum_flashcards`, `anthorum_openlabtwin`, `anthorum_family_tree`, `anthorum_repo_map` | One extension each, or a part of one: see below | yes |
| `anthorum_audio` | Record, trim and share a voice note | yes |
| `anthorum_scan` | Find a paper page in a photo and make it flat | no |
| `anthorum_import_core` (Rust) | Turn Markdown, Logseq and Obsidian notes into Typst | no |
| `anthorum_engine` (Rust) | The Typst engine for the command line and file previews ([README](../../packages/anthorum_engine/README.md)) | no |
| `typst_flutter` (Dart and Rust) | Typst, embeddings, import and the device tunnel inside the app ([README](../../packages/typst_flutter/README.md)) | yes |
| `button_walk` | The [every-button test](every-button.md) ([README](../../packages/button_walk/README.md)) | tests only |

The app and its Dart packages are one workspace: `workspace:` in the root `pubspec.yaml`, `resolution: workspace` in each package, one `pubspec.lock`. So the tests of a package run with the library versions that the app ships. A new package gets both lines; `flutter pub get` in any of the folders resolves them all. `button_walk` stays outside, because another app uses it too.

A package never imports the app. Code that needs no Flutter goes to `anthorum_core`, so the command line has it too.

## anthorum_ui

Import the file you need, such as `package:anthorum_ui/ds/ds.dart` or `package:anthorum_ui/table/content_list.dart`.

It holds what two sides need: the app and an extension that is a package of its own. A part that only the app uses stays in `lib/`. It knows no vault that is open, no sync and no screen of the app: those come in as arguments. Its tests are in `test/`, with the app's.

## Extensions that are packages

| Package | Extension | id |
|---|---|---|
| `anthorum_digitisation` | Digitisation, with the camera | `scan` |
| `anthorum_news` | News desk and channels | `news` |
| `anthorum_flashcards` | Flashcards | `flashcards` |
| `anthorum_openlabtwin` | OpenLabTwin: the lab's bookings and answers, loans on a page and on today, IADE calendars | `olt` |
| `anthorum_family_tree` | Family tree: the tree on a whiteboard, its table and life lines | `family` |
| `anthorum_repo_map` | A part of Developer (`dev`): the repo map page, its strips and its updates | `repo-map` |

The app knows them by one list, `lib/extensions.dart`, and one class, `AppExtension` (`packages/anthorum_ui/lib/extension.dart`): rows in More, in the menu of a page and on today, controls in the peek of a record, chips of a task, calendars, a tree for a whiteboard, a kind of whiteboard that it draws, its settings, and the kinds of page that offer no New. An extension that does something by itself (events, items for Incoming, a server it asks) gives an `ExtensionLife`; the home screen starts it, tells it about switches, days and changed pages, and disposes it (`lib/app_mobile/extension_lives.dart`). An extension that draws whiteboards of its own kind gives a `BoardKind` (`packages/anthorum_ui/lib/extension_boards.dart`); the whiteboard asks it for the control row, the marks on cards and lines, and the views that are not saved. What an extension needs from the app comes in as `ExtensionHost`. If it needs something new, add it there; never import the app.

The repo map is only a part of Developer, and the rest of Developer stays in the app. So it has a list (`repoMapParts`) and a class (`RepoMapPart`, `packages/anthorum_ui/lib/repo_maps.dart`) of its own, no switch, and no line in `packagedExtensions`. Without it a repository in the graph opens on GitHub. `tool/explore.sh` and the `repo-map` command need only `anthorum_core`.

To make one more extension a package:

1. Move its screens to `packages/anthorum_<name>/lib/src/`, and what they share with the app to `anthorum_ui`.
2. Write `lib/anthorum_<name>.dart` with a class that extends `AppExtension`.
3. Add its line to the list and its id to `packagedExtensions` in `lib/extensions.dart`, and the package to `pubspec.yaml` twice: under `workspace` and under `dependencies`.
4. Give the package its place in `design/features.json`: its folder in `files` of one feature (a folder is the one entry written by hand).

A build without some of them: `python3 tool/leave_out.py scan news`, `flutter pub get`, then build as always. Settings and Browse then don't list them. `flutter test $(python3 tool/leave_out.py --tests)` runs the tests that are left. A test that can compile without an extension but needs it to be there has the tag `extension`, or a `skip` for such a build. A vault that has one switched on keeps that choice for its other devices. CI builds the app without all of them on every pull request that changes code, and every night it runs the tests that are left: add `--exclude-tags extension`.

What stays in the app when an extension is left out: its files and rules in `anthorum_core` (the command line and the index use them), its texts in the list of extensions, for News desk the bot vaults in Settings and Incoming, for OpenLabTwin loans in suggestions and `/loan`, and for Family tree the fields of a person and sharing a family. A saved family tree is then a plain whiteboard in the list of whiteboards: it opens, can be changed, and keeps all that is in its file.

## anthorum_audio

Import `package:anthorum_audio/anthorum_audio.dart`.

- `AudioNoteRecorder` records AAC on a device and WAV on the web. AAC comes as separate frames (ADTS).
- `peaksFromLevels` and `peaksFromWav` make the picture of the sound.
- The M4A writer (`m4a_muxer.dart`) puts the same frames in an `.m4a` file, because messengers play that and not `.aac`. It answers null when it can't do it exactly; share the original then.

The package has no player and saves no files. That is in `lib/audio/`.

## anthorum_scan

Import `package:anthorum_scan/anthorum_scan.dart`. It is plain Dart and slow on a full photo, so call it in an isolate.

1. `decodePhoto` gives an upright picture.
2. `detectPage` looks for a page in a small grey copy (long side about `detectionSide` pixels). Null means that no clear page is in view. Give it the last outline as `previous` in a live view, so the outline does not jump.
3. `refinePage` sharpens the corners on a larger copy.
4. `AutoCapture` says when the outline has been still long enough, and does not take the same page twice.
5. `ViewFilter` is the black-and-white view. It is for looking and printing only: keep the colour page, because faint pencil gets lost.

The screens are in `packages/anthorum_digitisation`, the files of a scan in `packages/anthorum_core/lib/src/scan_archive.dart`.

## anthorum_import_core

The app calls it through `typst_flutter`. For a large folder there is a command, run in the package's folder:

```
cargo run --release --bin logseq_import -- <old vault> <Anthorum vault> --dry-run
```

Without `--dry-run` it writes. Quit Anthorum first and try it on a copy.

| Option | Meaning |
|---|---|
| (none) | The old vault is a Logseq graph. A page that exists already gets the text under "From Logseq" (with `--obsidian`: "From Obsidian") at its end |
| `--obsidian <tag>` | The old vault is an Obsidian vault. Every page gets the tag, and pictures go to `assets/obsidian/<tag>/` |
| `--only <file>` | With `--obsidian`: only the paths listed in this file |
| `--assets-from <folder>` | With `--obsidian`: look for pictures here too |

An Obsidian page remembers its tag and old path (`import_source_path`), so a second run leaves it out. Use the same tag again, or every page is imported twice. The rules for each kind of text are in the tests of the package.

After a change here, build the native library again (`tool/setup_typst_native.sh`), or the app keeps the old converter.
