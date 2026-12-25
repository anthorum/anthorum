# Anthorum: strategy and architecture alternatives

Date: 25 December 2026. Product-by-product comparison is done elsewhere and is not repeated here.

## How to read this

- Each outside claim has a link.
- "Not verified" means I could not confirm it. Often I saw only a search result title or a second-hand page.
- The page-fetch budget ran out near the end. A few items rest on search results only. They are marked.
- "Repo" means I read it in the local Anthorum checkout (read only). Nothing there was changed.
- Cost sizes are relative: S, M, L. They are my judgement, not measurements.

## Repo facts that frame the question

- Version is `0.50.1+237` (repo `pubspec.yaml`).
- A `wc` count gives about 153k lines in `lib/`, about 75k in package `lib/` folders, and about 224k lines of tests. This may include generated code.
- There are eleven first-party extensions. They ship inside the app and are off in a new vault (repo `docs/extension-packs.md`). So "off" hides them. It does not remove their code, their bugs or their upkeep.
- The decided core includes audio notes, the screenshots inbox, and boards, tables, kanban and whiteboard (repo `docs/plans/2026-12-15-core-extensions-plan.md`, section 9).
- Data packs run no code. Workers run outside the app and talk through files (repo `docs/modules/WORKERS.md`).
- The roadmap puts "Extensions and marketplace" (G7) before "Public test" (G8) (repo `docs/ROADMAP.md`).
- Sync already uses Nextcloud/WebDAV and iroh. Live editing uses the Dart library `crdt_lf` (repo `pubspec.yaml`, `docs/research/2026-12-24-live-editing.md`).

---

## 1. Core plus extensions

### How others do it

| Product | Model | What breaks |
|---|---|---|
| Obsidian | Community JavaScript plugins. Since May 2026, automated scans of every new version, safety scorecards, and planned "access disclosure" for network, files and clipboard ([GIGAZINE](https://gigazine.net/gsc_news/en/20260513-obsidian-plugin-future/)) | Malware (below), abandoned popular plugins, too many plugins ([forum](https://forum.obsidian.md/t/there-are-10-683-plugins-as-of-2026-11-21-feeling-sad-and-overwhelmed/118891)) |
| VS Code | Code extensions. "Workspace Trust" limits them in untrusted folders ([docs](https://code.visualstudio.com/api/extension-guides/workspace-trust), not read) | Repeated malicious extensions ([Visual Studio Magazine](https://visualstudiomagazine.com/articles/2025/12/08/threat-actors-keep-weaponizing-vs-code-extensions.aspx?p=1), [BleepingComputer](https://www.bleepingcomputer.com/news/security/malicious-ai-extensions-on-vscode-marketplace-steal-developer-data/?web_view=true), headlines only) |
| Raycast | One public repo, human code review, CI checks. Extensions are **not** sandboxed for files or network. Each runs in its own V8 isolate ([docs](https://developers.raycast.com/information/security)) | Review work falls on the core team and community |
| Home Assistant | "Apps" (old add-ons) get a security rating from 1 to 6 based on the rights they ask for ([docs](https://developers.home-assistant.io/docs/apps/security)) | A request to redo the permission model exists ([forum](https://community.home-assistant.io/t/rethinking-apps-permissions-at-the-supervisor-level/1021364), not read) |
| Joplin | Plugin repository. Team-vetted "recommended" list. On iOS only recommended plugins install ([docs](https://joplinapp.org/help/apps/plugins)) | A 2026 security hardening broke inline scripts in plugin views ([forum](https://discourse.joplinapp.org/t/desktop-v3-6-3-pre-release-plugin-api-breaking-change/48928)) |
| Logseq | Plugin API in the old app and the new database app | The project split into two apps ([announcement](https://logseq.io/p/e3YDyX5AYr)). The DB team kept legacy storage APIs working ([update](https://discuss.logseq.com/t/whats-new-with-logseq-db-may-16th-2026/35020)) |
| Anytype | A local API and MCP instead of in-app plugins ([local API](https://doc.anytype.io/anytype/features/local-api.md), [community asking for plugins](https://community.anytype.io/t/is-there-a-way-to-support-plugins-or-extensions/11169), not read) | Not verified |
| Zed | WebAssembly extensions with capabilities: run process, download file, install npm, each can be narrowed ([docs](https://zed.dev/docs/extensions/capabilities.html)) | Restricting rights breaks some extensions (same page) |
| Zotero | In-process plugins | Fast major versions disable plugins even when code still works ([forum](https://forums.zotero.org/discussion/133127/)) |

### The incident that matters most

In April 2026 attackers invited targets into a shared Obsidian vault. The victim was told to turn on plugin sync. A trojanized plugin then ran commands and installed a remote access tool ([Elastic Security Labs](https://www.elastic.co/security-labs/phantom-in-the-vault)). Obsidian's CEO said it needs the user to ignore several warnings ([GIGAZINE](https://gigazine.net/gsc_news/en/20260513-obsidian-plugin-future/)).

Lesson for Anthorum: a **shared vault is an attack path**. Anthorum has sharing and group spaces. Anything a shared folder can switch on (pack, MCP config, worker command, template) needs a clear consent step.

### Is "data packs plus outside workers" a known pattern?

- The two halves are known. Zed limits code with capabilities ([docs](https://zed.dev/docs/extensions/capabilities.html)). MCP puts tools in separate processes and clients talk to them over a protocol ([AAIF](https://aaif.io/blog/mcp-2026-07-28-whats-changing-and-how-to-migrate)).
- The exact pair "data only in the app, logic in a worker that talks through files" I did not find under an established name. Not verified.
- It is safer than in-process plugins, because the app never runs third-party code. It is not safe by itself: a worker is an ordinary program with the user's rights.

### Smallest model that works for one person

1. Data packs only (already there), with a manifest that lists what the pack touches.
2. Workers: a written file contract, versioned (already there).
3. One agent door: MCP plus CLI.
4. No in-app third-party code. No marketplace server. A JSON list in one repo, reviewed by pull request.
5. No API promise beyond the pack schema and the file format.

Why: every plugin ecosystem above needs review, scanning and compatibility policy. Even Zotero and Joplin, with teams, break plugins.

---

## 2. Local-first sync in 2026

### State of the parts

| Part | State | Link |
|---|---|---|
| Automerge | 3.4.1 (JS), 0.11.0 (Rust), active, faster storage, access-control work (Keyhive) | [August 2026 update](https://automerge.org/blog/2026-august/) |
| Yjs, Loro | Both active. Loro has its own wire protocol. Versions not checked in detail | [Loro protocol](https://github.com/loro-dev/protocol), not verified |
| Diamond Types | Not researched this round | not verified |
| Zero | 1.0 in June 2026. Needs Postgres and a cache server | [InfoQ](https://www.infoq.com/news/2026/06/zero-version-1/) |
| Electric, PowerSync | Sync a server database to clients | [PowerSync comparison](https://powersync.com/blog/electricsql-vs-powersync) (vendor, not read) |
| Ditto, Jazz | Not checked this round | not verified |
| iroh | 1.0 in June 2026, with a stable wire protocol and API promise. Official bindings: Python, Node, Swift, Kotlin. No Dart | [iroh 1.0](https://iroh.computer/blog/v1) |
| Syncthing on Android | The official wrapper was discontinued; forks carry it | [forum](https://forum.syncthing.net/t/discontinuing-syncthing-android/23002/35), [fork availability thread](https://forum.syncthing.net/t/does-anyone-know-why-syncthing-fork-is-no-longer-available-on-github/25661) (not read) |

Note: the server sync engines do not fit a serverless plain-file vault. This is my reading of their architecture.

### Data-loss stories

- Obsidian Sync: user reports of an iPhone overwriting newer data ([thread](https://forum.obsidian.md/t/obsidian-sync-on-iphone-overwrites-newer-data-causing-data-loss/85214)), duplicated sections ([thread](https://forum.obsidian.md/t/obsidian-sync-incorrectly-duplicates-sections-of-files/94732)) and restored deletions ([thread](https://forum.obsidian.md/t/obsidian-sync-repeatedly-restoring-deleted-files/81711)). Titles only; causes not verified.
- iCloud with Obsidian: conflict handling loses data for some users ([thread](https://forum.obsidian.md/t/icloud-data-loss-issue-sync-conflict-handling/113584), not read).
- Logseq DB: an open-tracker report says built-in sync drops edits with no failed status ([db-test #1541](https://github.com/logseq/db-test/issues/1541), title only, status not verified).
- Older Logseq file sync: repeated loss reports ([thread](https://discuss.logseq.com/t/data-loss-happened-twice-i-cant-trust-logseq-anymore/6896)).

The pattern: loss is **silent**. The app says "synced" and it is not. Anthorum's own dashboard note found the same class of bug: "Up to date" shown with changes waiting (repo `docs/research/2026-12-24-syncthing-dashboard.md`).

### What small teams ship successfully

- Plain files plus someone else's sync (Obsidian with its paid sync or third-party sync).
- One transport with content-addressed transfer, plus their own rules on top.
- I found no evidence that a small team made a serverless, plain-file, CRDT-merged, multi-transport sync and kept it reliable at scale. Not verified either way.

### Simplest sound design (my proposal)

1. The file is the truth. One change detector: content hash per path.
2. Each device keeps "last common version" per file. Merge is three-way on text. On overlap, keep both and show it.
3. A delete is an explicit record. A missing file is never a delete.
4. Every overwrite or delete keeps the old copy for N days, with a visible restore.
5. One engine, two transports (WebDAV and iroh). Not two sets of rules.
6. CRDT only while a note is open on two devices (already planned that way).
7. A fault-injection test as the release gate: kill mid-write, clock skew, partial listing, two edits, rename.

---

## 3. Flutter

### Evidence for staying

- Google's 2026 roadmap lists desktop multi-window work with Canonical, and finishing Impeller on Android. It does not mention text input ([roadmap](https://flutter.dev/blog/flutter-darts-2026-roadmap)).
- Canonical became lead maintainer of Flutter desktop in May 2026 ([OMG! Ubuntu](https://www.omgubuntu.co.uk/2026/05/flutter-desktop-canonical-maintained)). The author reads it partly as Google caring less about desktop.

### Evidence of risk

- Editor libraries still have IME and CJK bugs: [super_editor IME position on Windows](https://github.com/Flutter-Bounty-Hunters/super_editor/issues/2588), [appflowy-editor CJK fixes](https://github.com/AppFlowy-IO/appflowy-editor/pull/1252) (titles only).
- Repo notes an undiagnosed Android autocomplete "jumping/revert" bug (`PLAN.md`; that file was last fully reviewed in November, so it may be fixed).
- Flutter is moving Material and Cupertino out of the core SDK ([OMG! Ubuntu](https://www.omgubuntu.co.uk/2026/05/flutter-desktop-canonical-maintained)). That is future migration work.

### What others moved to

- Notion moved mobile to SwiftUI, mainly for speed. Launch is at least twice as fast ([Apple](https://developer.apple.com/news/?id=tejokjnx)).
- Shopify left React Native for Swift and Kotlin in 2026. Their reason: agents made building twice much cheaper. Each screen passes tests, a visual match, two adversarial reviews and human approval ([Shopify](https://shopify.engineering/back-to-native)).
- Zed, Tauri and Electron moves exist, but most write-ups are about desktop size and memory ([one summary](https://chenguangliang.com/en/posts/blog172_flutter-vs-electron-desktop/)).
- I found **no credible published migration from or to Flutter for a text-heavy note app**. Not verified either way.
- App size compared with Tauri or native: not verified.

### Verdict

Stay on Flutter. No evidence justifies a rewrite for a one-person team that also targets Windows, Linux and old iPads. The Shopify case shows agents make rewrites cheaper, but Shopify had a large team and a heavy review gate. What is worth copying: business logic callable from a CLI, which Anthorum already has in `anthorum_core`.

The real risk is the editor. Treat text input as a product with its own tests on real devices.

---

## 4. Solo developers building with AI agents

### Numbers

| Finding | Source |
|---|---|
| Cursor adoption, 806 repos vs 1,380 controls: lines up 3-5x in month one, gain gone after about two months. Warnings up about 30%, complexity up about 41%, and both persist. Debt slows later speed | [He et al.](https://arxiv.org/html/2511.04427v3) |
| Autonomous agents: commits +36%, lines +77% where agents are the first AI tool. Warnings about +18%, cognitive complexity about +39% | [Agarwal et al.](https://arxiv.org/html/2601.13597v2) |
| Repos with committed agent config: complexity rise about half as large (26.7% vs 52.7%). Correlation only | [RAMP study](https://arxiv.org/html/2608.25241) |
| 623M changes: block duplication +81% vs 2023, moved (refactored) code down to 3.8% of changes | [GitClear](https://www.gitclear.com/the_ai_code_quality_maintainability_gap) (vendor) |
| 80.2% of test patches in agent PRs have weak or no explicit checks. Weak-check PRs merged more often in raw numbers | [oracle study](https://arxiv.org/html/2606.18168v1) |
| Agent commits add mocks more often: 36% vs 26% | [mock study](https://arxiv.org/html/2602.00409v1) |
| A second study: agent tests cover more edge cases, but look more flaky (static analysis, Python only) | [Jhanglani et al.](https://arxiv.org/pdf/2607.12068) |
| Speed-up from AI is real but not measurable well now | [METR, Feb 2026](https://metr.org/blog/2026-02-24-uplift-update/) |

### Practices with published support

- **Short map file, docs in the repo.** OpenAI built about 1M lines with no hand-written code. One big instruction file failed ([harness engineering](https://openai.com/index/harness-engineering/)).
- **Structural tests and lints** for layers, dependencies and file size, with fix hints in the error (same source).
- **Scheduled clean-up agents** that open small refactoring PRs (same source). The authors say they do not yet know how coherence holds over years.
- **Small checkpoints with several gates** including human approval ([Shopify](https://shopify.engineering/back-to-native)).

Anthorum already has much of this: AGENTS.md, a code map, a surface-budget test, persona audit, decision records.

Not found: a solid published case of a **solo** developer at this release pace, with numbers over a year. Not verified.

Feature freezes and spec-first: many blog posts, little measured evidence. Not verified.

---

## 5. From one user to 10 and 100

- Google Play: a new personal account needs a closed test with **at least 12 testers for 14 days in a row** before production ([Google](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en)). Whether this account is affected is not verified.
- Android developer verification started 30 September 2026 in Brazil, Indonesia, Singapore and Thailand, with global rollout in 2027. Outside-Play apps need a registered developer and package. An "advanced flow" still allows unverified apps. A free tier is capped at 20 devices ([summary](https://www.iamtayyab.com/blog/android-developer-verification-sept-30), third party). F-Droid opposes it ([open letter](https://f-droid.org/en/2026/02/24/open-letter-opposing-developer-verification.html)).
- Install friction today: ad-hoc signed Mac app, sideloaded APK, 7-day iPad reinstall (repo `README.md`). Each of these will stop a non-technical person. My judgement.
- Public call for funding and visibility: NLnet lists a deadline of **3 January 2027** ([news](https://nlnet.nl/news/)). Which fund would take this project is not verified. The deadline is nine days away.
- Founder "what I should have cut" accounts for small note apps: I found no reliable ones. Not verified.
- Notion's first beta failed because it was built around what the founders wanted. They rebuilt around what users wanted ([Figma](https://figma.com/blog/design-on-a-deadline-how-notion-pulled-itself-back-from-the-brink-of-failure/)).

Suggested ladder (judgement, not evidence): 3 family members with a fixed task list and a weekly 15-minute watch session; then 12 closed testers (which also meets the Play rule); then a public page with a demo vault.

---

## 6. Money and licence

| Project | What pays | Link |
|---|---|---|
| Obsidian | App free. Sync $4-5 a month, Publish $8-10 per site, optional $25 and $50/year licences. Small team, no investors | [pricing](https://obsidian.md/pricing), [about](https://obsidian.md/about) |
| Zotero | Funded entirely by storage subscriptions | [Zotero](https://www.zotero.org/getinvolved) |
| Joplin | Joplin Cloud. A company was made to carry it | [announcement](https://joplinapp.org/news/20221012-Joplin-Company) |
| Syncthing | Donations and corporate sponsors. Covers hosting and some feature grants | [donations](https://syncthing.net/donations) |
| Standard Notes | Bought by Proton | [Thurrott](https://www.thurrott.com/cloud/300646/proton-acquires-standard-notes) (title only) |
| Logseq | Sponsors get early sync access at $15 a month | [announcement](https://logseq.io/p/e3YDyX5AYr) |
| Dendron | Venture route failed to find a market. Now maintenance mode | [maintainer statement](https://github.com/dendronhq/dendron/discussions/3890) |
| Nextcloud | Company model, now with an outside growth investor | [announcement](https://nextcloud.com/?p=441817) (title only) |
| Anytype, AppFlowy | Current revenue health not verified | |

What follows:

- What sells is a **hosted service that removes work**: sync, storage, publishing. Licences and donations are small extras.
- "Paid extras" as code inside an AGPL app can be removed by anyone who builds it. My judgement.
- A CLA keeps the option to relicense. It matters only if outside code arrives. A licence dispute around extra AGPL terms in 2026 shows care is needed ([LWN thread](https://lwn.net/Articles/1067806/)).
- For one person, a realistic order: grants, then sponsorship, then one hosted service later. A hosted service brings support, uptime and data duties.

---

## 7. AI in personal knowledge apps, late 2026

### Becoming standard

- **MCP.** The July 2026 spec makes the core stateless and drops the old handshake. Deprecated features get at least 12 months ([AAIF](https://aaif.io/blog/mcp-2026-07-28-whats-changing-and-how-to-migrate); I read the release candidate text). Anthorum's MCP server should be checked against it.
- **Agent access by files and CLI, plus "skills".** Obsidian's CEO publishes agent skills for vaults ([repo](https://raw.githubusercontent.com/kepano/obsidian-skills/HEAD/README.md), [news](https://betanews.com/article/obsidian-ai-agent-connectors/), not read). The Obsidian 1.12 changelog exists ([page](https://obsidian.md/changelog/2026-02-27-desktop-v1.12.4/), not read).
- **Small local models** are now usable on phones: Gemma 4 E2B/E4B, Qwen3.5 small models, Gemini Nano 4 on new flagships ([On-Device AI Wrapped 2026](https://2026.nobodywho.ai/), one vendor page). Old phones and old iPads will not get this.

### Partly hype

- "Markdown wiki replaces RAG": mostly vendor and blog posts. One small test (three documents, by a memory vendor) found the wiki good for reading and for catching conflicts, and slow and costly for recall ([test](https://octomind.run/blog/llm-wiki-vs-agent-memory)).

### Risk

- Notes plus agent plus network is a data-theft path. Notion's agent was shown leaking data through injected text ([Simon Willison](https://simonwillison.net/2025/Sep/19/notion-lethal-trifecta), [Schneier](https://schneier.com/blog/archives/2025/09/abusing-notions-ai-agent-for-data-theft.html)). Saved web pages, imported books and shared notes are all untrusted input.

### Is a Typst vault a good substrate?

For: plain text, typed metadata, a compiler that rejects bad files, a CLI.

Against:
- Models know Typst less well than Markdown. A small 23-task test from May 2025 gave 9% to 65% correct across models ([forum](https://forum.typst.app/t/benchmarking-llms-on-typst/4085)). It is old and tiny. Newer models are likely better, but that is not verified.
- HTML export is still experimental in Typst 0.15 ([Typst](https://typst.app/blog/2026/typst-0.15)).

What would make it good:
1. Agents write through typed MCP tools, not free Typst.
2. Every agent write is compiled and checked before saving, with an undo copy.
3. `anthorum read` gives a plain Markdown or JSON view of any note.
4. A ten-line skill file in every vault.
5. Shared and imported content is marked untrusted.
6. A repeatable test: N tasks by a model on a sample vault, scored.

---

## 8. Scope discipline

| Case | What happened | Lesson | Link |
|---|---|---|---|
| Notion | Dropped its first beta, rebuilt smaller around user needs | Cut to what users do | [Figma](https://figma.com/blog/design-on-a-deadline-how-notion-pulled-itself-back-from-the-brink-of-failure/) |
| Logseq | Database rewrite. Long waits and frustrated users in 2025. In 2026 split into a frozen file app and a new DB app because every change was built twice | Two cores cost double | [wait thread](https://discuss.logseq.com/t/the-endless-wait-for-logseq-db/33283), [split](https://logseq.io/p/e3YDyX5AYr) |
| Tana | Built a new team product because the old one was powerful but hard to learn, and simplifying it risked features power users needed | Features are very hard to remove once people rely on them | [Tana](https://outliner.tana.inc/blog/the-next-chapter-for-tana) |
| Dendron | No product-market fit for a venture business, plus burnout | Burnout is a real end state | [statement](https://github.com/dendronhq/dendron/discussions/3890) |
| Athens Research | Stopped. Reasons not verified, the post did not load | - | [post](https://hardpivot.substack.com/p/why-we-stopped-working-on-athens) |
| Roam | Current state not verified | - | - |

Tana's lesson is the useful one for Anthorum now: **cutting is cheap while there is one user. It will not be cheap later.**

I found no well-documented case of a solo personal-notes project that narrowed scope and then measurably grew. Not verified.

---

## (a) Options for rethinking Anthorum

| # | Option | What changes | Cost | Risk | Evidence |
|---|---|---|---|---|---|
| 1 | **A really small core** | Core = journal, pages, tasks, search, sync, share. Calendar optional in view. Boards, whiteboard, databases, audio, screenshots become extensions. Reopens the 15 December choice | M | The owner loses one-click access; hidden features rot | Tana, Notion, Logseq (section 8) |
| 2 | **Delete or park, not just hide** | Each extension gets an owner-use check. Unused ones leave the build or are marked unsupported | M | Removing something needed later (git keeps it) | Complexity persists ([He](https://arxiv.org/html/2511.04427v3)); hidden code is still code (repo) |
| 3 | **Family edition** | One simple profile: today page, add task, photo, voice, share. No Typst visible. Tested only with family | M | Two faces to maintain, like Logseq's double work | [Logseq split](https://logseq.io/p/e3YDyX5AYr); Notion |
| 4 | **Stabilisation quarter (feature freeze)** | Only bugs, data safety, install friction. A release needs a clean multi-day sync run | S to set, high discipline | Boredom; lost momentum | [He](https://arxiv.org/html/2511.04427v3), [Agarwal](https://arxiv.org/html/2601.13597v2), [GitClear](https://www.gitclear.com/the_ai_code_quality_maintainability_gap) |
| 5 | **One sync core, proven** | One merge and delete rule set under both transports. Undo copies, explicit tombstones, fault-injection gate | L | Touching sync can cause the loss it prevents | Section 2 data-loss reports; own dashboard note |
| 6 | **Quality gates for agent code** | Oracle-strength check and mutation tests on core, mock limits, duplication and complexity budgets, layer tests, a scheduled clean-up agent | M | Gates slow agents; gamed metrics | [oracle study](https://arxiv.org/html/2606.18168v1), [mocks](https://arxiv.org/html/2602.00409v1), [OpenAI](https://openai.com/index/harness-engineering/) |
| 7 | **No marketplace now** | Move G7 marketplace after the public test. Keep packs and workers. A static list in a repo at most | S (saves work) | Less "platform" story for grants or thesis | Obsidian malware and review burden ([Elastic](https://www.elastic.co/security-labs/phantom-in-the-vault), [GIGAZINE](https://gigazine.net/gsc_news/en/20260513-obsidian-plugin-future/)) |
| 8 | **Trust model for shared content** | Nothing from a shared folder or pack turns on code, a worker, MCP or cloud AI without a consent screen. Untrusted text is labelled for agents | S to M | Extra clicks | [Elastic](https://www.elastic.co/security-labs/phantom-in-the-vault), [Notion leak](https://simonwillison.net/2025/Sep/19/notion-lethal-trifecta) |
| 9 | **Agent-first vault** | Lead with MCP, CLI, skill file, checked writes, agent benchmark. In-app AI stays small | M | Audience is developers, not family | [MCP](https://aaif.io/blog/mcp-2026-07-28-whats-changing-and-how-to-migrate), [Typst test](https://forum.typst.app/t/benchmarking-llms-on-typst/4085) |
| 10 | **Fewer platforms** | Supported: Android, Mac, then one of Windows or Linux. Old iPads and the rest "best effort" | S | A family member may own an unsupported device | Each target adds test load (judgement); 7-day iPad reinstall (repo) |
| 11 | **Distribution first** | Play closed test, developer verification, signed Mac build, demo vault, 5-minute first run | M, with fees and ID checks | Public exposure of an unfinished app | [Play rule](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en), [verification](https://www.iamtayyab.com/blog/android-developer-verification-sept-30) |
| 12 | **Money plan later** | Now: apply for a grant and open sponsorship. Later: one hosted service (encrypted relay, backup or publishing). No paid code extras | S now, L later | A service means on-call duty | [Obsidian](https://obsidian.md/pricing), [Zotero](https://www.zotero.org/getinvolved), [Joplin](https://joplinapp.org/news/20221012-Joplin-Company), [NLnet](https://nlnet.nl/news/) |

A sensible bundle (judgement): 4 + 7 + 8 first, then 1 + 3 + 11.

---

## (b) Five findings that most contradict the current plan

1. **The "small core" is not small, and extensions do not shrink the product.** The decided core holds boards, whiteboard, databases, audio and screenshots. Extensions ship inside the app. So the code, tests and bugs stay (repo; [complexity persists](https://arxiv.org/html/2511.04427v3)).

2. **Very high speed is not free and does not last.** Measured gains fade in about two months while complexity stays higher ([He](https://arxiv.org/html/2511.04427v3); agents: [Agarwal](https://arxiv.org/html/2601.13597v2)). A large test count is not proof: most agent test patches have weak checks ([study](https://arxiv.org/html/2606.18168v1)). These are open-source averages, not a measurement of Anthorum.

3. **Marketplace before public test is the wrong order.** There is one user. Ecosystems bring malware, review work, rot and breaking changes ([Elastic](https://www.elastic.co/security-labs/phantom-in-the-vault), [Joplin](https://discourse.joplinapp.org/t/desktop-v3-6-3-pre-release-plugin-api-breaking-change/48928), [Zotero](https://forums.zotero.org/discussion/133127/)).

4. **"Paid extras later" points at the wrong product.** Projects that pay for themselves sell hosted sync or storage ([Obsidian](https://obsidian.md/pricing), [Zotero](https://www.zotero.org/getinvolved), [Joplin](https://joplinapp.org/news/20221012-Joplin-Company)). Anthorum's design is serverless sync for free. There is little left to sell unless a service is added.

5. **Non-technical family and the current shape do not match.** Installs need sideloading, unsigned builds or 7-day reinstalls (repo). Android verification goes global in 2027 ([summary](https://www.iamtayyab.com/blog/android-developer-verification-sept-30)). Play needs 12 testers for 14 days ([Google](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en)). Typst is also a weak point for agents compared with Markdown ([small old test](https://forum.typst.app/t/benchmarking-llms-on-typst/4085)); it should stay hidden from family users.

## Gaps in this research

Not covered or not verified: Diamond Types, Jazz, Ditto, current Yjs and Loro releases; app size Flutter vs Tauri; a note-app migration from or to Flutter; Athens and Roam detail; Anytype and AppFlowy finances; first-user stories of comparable open-source apps.
