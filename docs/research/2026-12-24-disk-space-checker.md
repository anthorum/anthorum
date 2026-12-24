# Disk space checker: what exists and what we built (2026-12-24)

Owner, 2026-12-24: a tree of files and folders by the disk space they use, shown in our own tree and graph, with caches and other trash highlighted, from the start for Flutter/Dart, Rust and Python. Read from each project's public page; none was installed or measured. No code was copied.

| Tool | Licence | Tree of sizes | Knows trash, and how | Says why | Graph | Deletes |
|---|---|---|---|---|---|---|
| [gdu](https://github.com/dundee/gdu) (Go) | MIT | terminal, web treemap | in the web view: `node_modules` beside `package.json`, `target` beside `Cargo.toml`, `__pycache__`, package caches | "safe" or "review" | no | by hand |
| [dust](https://github.com/bootandy/dust) (Rust) | not checked | terminal, the largest entries at any depth | not on its page | no | no | no |
| [duvis](https://github.com/yamadashy/duvis) | MIT | terminal, web treemap, sunburst | by name: cache, build, log, installer, model cache | names the rule | no | never |
| [diskbroom](https://github.com/EfeHasNoLuck/diskbroom) | MIT | no, a report | by name; unclear names only beside a project file | sure or "medium" | no | not yet |
| [Mole](https://github.com/tw93/Mole) | GPL-3.0 | terminal | caches, project build files | no | no | yes |
| [kondo](https://github.com/tbillington/kondo) (Rust) | MIT | no | 20 project types by their project file | the project type | no | yes |
| [clean-dev-dirs](https://docs.rs/crate/clean-dev-dirs/2.8.0) (Rust) | MIT or Apache-2.0 | no | 16 languages by their project file | the project type | no | to the Trash |
| [SquirrelDisk](https://github.com/adileo/squirreldisk) (Tauri) | not checked | sunburst | not on its page | no | no | not checked |

## Taken as ideas

- **A project file must stand beside an unclear name** (kondo, diskbroom, gdu): `build` counts beside `pubspec.yaml`, `target` beside `Cargo.toml`. A folder with house plans called `build` stays out.
- **`CACHEDIR.TAG`** ([the convention](https://bford.info/cachedir/)): a program marks its own cache, so caches we have no rule for are found too.
- **The largest things at any depth** (dust): the list below the drawing.
- **Say why** (duvis): every highlighted thing says who makes it again.
- **Look, never delete** (duvis).

## Gaps this closes

- One view for disk space and for code: the same tree and graph show what fills a folder and which code is unused.
- Works in the app, on a phone too, not only in a terminal.
- Our first scan of a Mac no longer needs a hand-written `du` line: `anthorum disk-space <dir>`.

## Left out, and known limits

- Deleting: not asked for.
- Duplicate files: they need the content of the files to be read. The shared format already has the word.
- Sizes are file lengths. Files from 256 MB are checked with `du`, so a disk image that is mostly empty counts what it takes. A file with several hard links counts each time, and copies that share their blocks on a Mac count in full, so a total can be above what the disk reports.
- Swap and system snapshots are not files in a folder a person looks at, so they are not in the tree.
- On a phone: the open vault and the app's own files. Android and iOS don't let an app read other apps' folders.
