# Sample vault (the tutorial)

People see it as **Tutorial** (owner, 24 Dec 2026: "sample vault" is unclear); files and code keep the name sample vault.

A small made-up vault that shows a new person what Anthorum can do. Everything in it is invented, except the four papers lesson 8 cites and Fisher's iris measurements from 1936 (the corrected copy in scikit-learn).

- Files: `assets/sample_vault/`, shipped with the app. `lib/sample_vault.dart` reads them and `writeSampleVault` (`packages/anthorum_core/lib/src/sample_vault.dart`) writes them into a new vault. It takes the files as an argument, so a downloaded sample goes the same way.
- Opened from the first start ("Show me how it works") and from More > Help ("Learn it step by step") and More > Vaults ("Open the tutorial").
- It is always a vault of its own in app storage, so the person's notes are never touched. Opening it again goes back to the same one; after deleting it, the next opening makes a fresh one.

## What is in it

| Part | Shows |
|---|---|
| Today's journal page | the way in: a welcome, a link to the lessons, a task |
| `notes/start-here.typ` and `notes/tour-*.typ` | ten lessons, one per feature, each with something to try |
| `projects/spring-planting.typ` and its board | tasks in every state, subtasks, dates and order for the board, table and timeline |
| people, places, an organization, an event | entity pages, links both ways, the family tree |
| article, paper, screenshot, recording, picture, CSV table | one of each kind the Library lists |
| `notes/tour-research.typ`, `_system/bibliography.yml`, `assets/data/iris.csv` | hard formulas, real sources, a chart drawn from a table |
| `notes/garden-words.typ` | a page of flashcards, used in lesson 7 |

Family tree, Flashcards and Research are on in it, because the lessons show them. A person's own new vault still starts with every extension off.

## Dates

The sample looks like it was written this week. Files and paths hold tokens that are filled in when it is made:

| Token | On 24 Dec 2026 |
|---|---|
| `__iso_p3__` | `2026-12-27` (three days ahead) |
| `__iso_m1__` | `2026-12-23` (a day ago) |
| `__ymd_m1__` | `20261223` |
| `__ym_m0__` | `2026/12` |

## Changing it

- A new feature for users gets a line or an example here, in simple words, with the names the app shows.
- A new folder needs its line under `assets:` in `pubspec.yaml`.
- Android leaves out folders that start with `_` by default; `ignoreAssetsPattern` in `android/app/build.gradle.kts` keeps them, and the release builds check it with `tool/assert_tutorial_packed.py <apk or aab>`.
- `test/vault/sample_vault_test.dart` checks that the app ships every file, that every link, file and board card leads somewhere, and that each kind of content and task state is there.
- A test that needs a filled vault can call `writeSampleVault` with the files from disk, as that test does.

## What we took from others (24 Dec 2026)

| App | What it does | Taken or left |
|---|---|---|
| Obsidian, [sandbox vault](https://obsidian.md/help/sandbox) | a separate practice vault, opened from Help | taken: apart from the person's notes. Users [ask for it at the first launch](https://forum.obsidian.md/t/add-a-tutorial-sandbox-entry-to-the-first-launch-vault-manager/122220), so ours is there too |
| Logseq, demo graph | a new user starts inside it | left: new users [did not understand where they were](https://discuss.logseq.com/t/this-is-a-demo-graph-huh/10642). Ours is a choice, and the first line says what it is |
| SilverBullet, [first run talk](https://community.silverbullet.md/t/first-run-experience-and-onboarding/4049) | users dismiss pop-up tours and ask for short topics | taken: pages by topic, no pop-ups |

No text or code was copied.
