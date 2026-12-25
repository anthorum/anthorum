# C1. Whole-product comparison: Anthorum and its alternatives

Date: 25 December 2026.

## How to read this

- Every claim about a product has a source link in its section or line.
- "nv" means not verified today.
- "Inference" means my judgement, not a sourced fact.
- Pages were read through a fetch tool that summarises them. Some are third-party reviews. Re-check exact prices and limits before you quote them.
- The web-fetch budget (shared by all agents) ran out near the end. So some licences, star counts, platforms and team sizes are nv.
- Complaints are examples from forums and issue trackers. They are not measured rates.
- I did not install or test any product.
- Claims about Anthorum come from its repository (`README.md`, `CHANGELOG.md`) and from the task brief. I did not test the app.

---

## 1. Comparison table

| Product | What it is | Platforms | Licence / price | Storage | Sync; offline between devices | Extensions | AI; local models | First-time user | Team / funding |
|---|---|---|---|---|---|---|---|---|---|
| Obsidian | Markdown vault app | Desktop, mobile | Closed (nv); app free, Sync $4–5/mo | Plain Markdown | Own paid cloud; no built-in P2P (nv) | ~11,800 plugins | Plugins and agent connectors; local via plugins (nv) | Simple core, easy to over-build | Small, bootstrapped |
| Logseq | Outliner and graph | Desktop, mobile beta | AGPL-3.0 | New: SQLite database. Old: Markdown/Org | Own sync in beta, self-host option | Plugins (count nv) | CLI for agents; local nv | Outliner habit needed | Small; funding nv |
| Anytype | Encrypted object workspace | Desktop, mobile (nv) | Source-available apps, MIT protocols; free–$16/mo | Own object store | P2P own devices; backup node | nv | No built-in AI; API and MCP | Learning curve | VC, $13M+ Series A |
| AppFlowy | Open Notion-like | 5 (desktop, iOS, Android) | AGPL client; Pro $12/member/mo | Database | Own or self-hosted cloud | nv | Ollama mentioned | Notion-like (inference) | $6.4M seed (2023) |
| AFFiNE | Docs plus whiteboard | 5 and web | MIT editor, EE server; Pro from $6.75/mo | Database | Cloud or self-host; local free | nv | Cloud AI; local not named | Broad, two modes (inference) | nv |
| SiYuan | Block notes, self-host | 5, HarmonyOS, Docker | AGPL-3.0; $64 or $148 once | Own files (.sy, nv) | Paid official, S3/WebDAV, self-host | Plugins, snippets | OpenAI-compatible, Ollama | Dense (inference) | Chinese company; funding nv |
| Joplin | Open notes app | Desktop, mobile (nv) | Open (nv); Cloud from €2.40/mo | Markdown in own database (nv) | Cloud, Server, third-party | Plugins (count nv) | Built-in, off by default; local ok | Plain and familiar (inference) | Small; funding nv |
| Notesnook | E2E encrypted notes | Cross-platform (nv) | Open (nv); free, $1.67–7.50/mo | Encrypted database (nv) | Own cloud; self-host guide | nv | nv | Simple (inference) | Small; nv |
| Trilium | Hierarchical knowledge base | Desktop, web, Android | Open (nv); free | Database (nv) | Own server | Scripting (nv) | Cloud providers; local nv | For tinkerers (inference) | Community |
| Standard Notes | Encrypted notes | Cross-platform (nv) | Free, $90 or $120/yr | Encrypted | Own cloud; offline access | nv | nv | Very plain | Owned by Proton |
| Capacities | Object-based notes | Desktop, mobile | Closed (nv); free, $9.99/mo | Own cloud, offline-first move | Own cloud | nv | Assistant, own providers | New data model to learn | Seven people, bootstrapped |
| Tana | Typed outliner, now meetings | Desktop, mobile | Closed (nv); price nv | Cloud (nv) | Cloud (nv) | nv | AI-centred | Hard | VC, $25M round (2025) |
| Reflect Open | Daily-notes app | Mac beta, iOS TestFlight | MIT; Mac free | Plain Markdown | iCloud or Git | nv | Own cloud keys | Very simple (inference) | Small; nv |
| Heptabase | Visual cards and whiteboards | Desktop, mobile (nv) | Closed (nv); paid | nv | Own cloud (nv) | nv | Agent, MCP, open models | Visual, guided (inference) | ~$2.2M |
| Notion | Cloud workspace | All (nv) | Closed; free, $10, $20 | Cloud database | Cloud; partial offline | Templates, integrations (nv) | Built-in cloud AI | Easy start, grows complex | Large; $275M round (2021) |
| Day One | Journal app | Apple, Android, others (nv) | Free, $49.99, $74.99/yr | Own database, export | Own cloud, paid for unlimited sync | None (nv) | Gold tier AI; local nv | Very easy | Automattic |
| Journey | Journal app | iOS, Android, web | $6.99/mo or $49.99/yr | nv | Own cloud, subscription | None (nv) | "Pal" chat, on-device reflections | Easy | Small Singapore company |
| Apple Journal | Built-in journal | iPhone, iPad, Mac | Free with device | Closed | iCloud only | None | On-device suggestions (nv) | Easiest | Apple |
| SilverBullet | Programmable Markdown wiki | Browser app, self-host | Open (nv) | Markdown | Own server | Libraries, Lua | MCP endpoint | For programmers | Small; nv |
| Zettlr | Academic Markdown editor | Desktop | GPL (not re-verified) | Markdown | None own (nv) | No plugin system (nv) | Usage policy only | For academics | Main author posts alone |
| Orgzly Revived | Org outline and tasks on Android | Android | GPL-3.0 | Plain Org files | Folder, WebDAV, Dropbox | None (nv) | None (nv) | For Org users | Community fork |
| Typst web app | Online Typst editor | Web | Free, $7.99, $19.99/seat | Cloud projects | Cloud; offline nv | Typst packages (nv) | nv | For writers of papers | Company; funding nv |
| tinymist | Typst language server | Editor extension | Open (nv) | Your .typ files | None | It is an extension | None (nv) | Developers | Community |
| InkyCap | Typst PKM app | Linux, Windows, community Mac | LiLiQ-P | Plain Typst | Git | nv | No generative AI | Academics | One developer |
| Tolaria (new) | Markdown vault, git-first | Mac, Win, Linux, iOS beta | AGPL-3.0 | Plain Markdown | Any git remote | nv | MCP, coding agents | For developers | One creator |
| anarlog (new) | Local meeting notetaker | Desktop, mobile beta | MIT plus commercial parts | SQLite plus files | Opt-in encrypted cloud | nv | Ollama, LM Studio | Easy, one job | Small company |
| outl (new) | Markdown outliner with P2P | nv | MIT | Markdown plus op logs | P2P, LAN discovery (beta) | nv | nv | For enthusiasts (inference) | nv |

---

## 2. Product notes: what changed in 2026 and what users complain about

### Obsidian
- 2026 changes: CLI since 1.12 and Bases ([earlier repo note](https://obsidian.md/changelog/2026-02-27-desktop-v1.12.4/)). Native mobile interface, scanning, drawing, quick and voice capture, default template, tag renaming in 1.16 ([changelog](https://obsidian.md/changelog/)). AI agent connectors announced 25 November ([BetaNews](https://betanews.com/article/obsidian-ai-agent-connectors/)).
- Plugins: automated review of every version from May 2026. The team said it could not keep up with submissions ([Obsidian blog](https://obsidian.md/blog/future-of-plugins/)). The directory went from 2,695 (Dec 2025) to 11,779 (16 Dec 2026). Median downloads of new plugins are far lower ([FourWeekMBA, from the public release data](https://fourweekmba.com/ai-obsidian-plugins-grew-4-3x-ai-took-14-9-of-new-downloads/)).
- Price: [pricing page](https://obsidian.md/pricing). About 3–4 million users is an informal CEO estimate; bootstrapped ([Fueler](https://fueler.io/blog/obsidian-usage-revenue-valuation-growth-statistics)).
- Complaints: Sync duplicates text, still reported 14 December ([forum](https://forum.obsidian.md/t/obsidian-sync-incorrectly-duplicates-sections-of-files/94732?page=6)). iOS sync overwrites newer files, open thread, last post September ([forum](https://forum.obsidian.md/t/obsidian-sync-on-iphone-overwrites-newer-data-causing-data-loss/85214?page=3)). Plugin overload ([forum thread](https://forum.obsidian.md/t/there-are-10-683-plugins-as-of-2026-11-21-feeling-sad-and-overwhelmed/118891), title only). Beginners over-build and add plugins to fix friction ([forum, March](https://forum.obsidian.md/t/observed-beginner-failure-patterns-proposal-minimal-mode-onboarding/111825)).

### Logseq
- Split on 24 April: "Logseq OG" keeps Markdown files with security fixes only. "Logseq" is the database version ([announcement](https://logseq.io/p/e3YDyX5AYr)).
- Database version still beta: 2.0.4 on 4 December ([releases](https://releasebot.io/updates/logseq)). The README says data loss is possible; mobile and real-time collaboration are alpha ([GitHub, 46k stars, AGPL](https://github.com/logseq/logseq)).
- Complaints: loss of plain files, years of stall, long beta, slow and buggy, weak mobile. Praise: tags on blocks, agent CLI, one-way Markdown mirror ([Hacker News](https://news.ycombinator.com/item?id=48896229)).

### Anytype
- 2026: announced "Anytwo", a rebuilt platform with a new editor, mini-apps and optional agent AI. The old one stays available ([Thurrott, September](https://www.thurrott.com/?p=341552)).
- Price, licence, storage, no built-in AI, local API and MCP, key loss is permanent ([review](https://amoymedia.com/articles/anytype-review)). Funding and VC worries, free storage cut from 1 GB to 100 MB ([community thread](https://community.anytype.io/t/balderton-capital-vcware-and-anytype-s-future/29542)).
- Own devices sync peer to peer; work with others goes through a sync node ([community](https://community.anytype.io/t/enabling-local-first-collaboration-beyond-the-lan/31044), from the repo note of 24 December).
- Complaints: weak export, AI before core fixes, forced relearn with Anytwo ([user leaving](https://community.anytype.io/t/why-im-leaving-anytype/31297)). A settings bug switched some local-only users to network sync; fixed ([post-mortem, February](https://community.anytype.io/t/port-mortem-local-only-mode-and-sync-bug/30158)).

### AppFlowy
- Platforms, licence, price, Ollama mention, 0.15 dashboards, 0.15.3 on 11 December ([third-party review](https://www.promptquorum.com/power-local-llm/appflowy-review)). Seed of $6.4M ([blog, 2023](https://appflowy.com/blog/seed)).
- Complaints: data-loss issues ([#8455](https://github.com/AppFlowy-IO/AppFlowy/issues/8455), where the team says reports stopped after a sync rewrite; [#9161](https://github.com/AppFlowy-IO/AppFlowy/issues/9161) and [#9181](https://github.com/AppFlowy-IO/AppFlowy/issues/9181), titles only).

### AFFiNE
- Licence split, price, cloud-only AI, latest stable 0.27.4 from August ([third-party review](https://www.promptquorum.com/power-local-llm/affine-review)).
- 0.27: importers for OneNote, Obsidian, Bear and Notion; calendar view. Breaking: clients older than 0.26 cannot sync with the new server ([Elestio, July](https://blog.elest.io/affine-0-27-new-importers-calendar-view-and-a-sync-warning/)).
- User complaints: nv.

### SiYuan
- Platforms, price, sync, plugins, AI, about 46,400 stars ([third-party review](https://www.promptquorum.com/power-local-llm/siyuan-review)).
- 2026: serious security reports. A note synced from another user could run code on desktop (CVSS 9.0, fixed in 3.6.4) ([CERT.hr](https://cve.cert.hr/cve/CVE-2026-39846)).
- User complaints: nv.

### Joplin
- 2026: AI chat (beta), semantic search, MCP server, whiteboards, Obsidian import, AI off by default with a local choice, a security review with 50+ fixes ([news feed](https://joplinapp.org/rss)). Prices ([plans](https://joplinapp.org/plans/)).
- Complaints: a user worried that core work drifts and that messaging looks AI-made; maintainer answered ([forum, July](https://discourse.joplinapp.org/t/is-joplin-ok/50447)). Cloud price jump ([thread](https://discourse.joplinapp.org/t/joplin-cloud-price-jump/48124), title only). Slow sync and iOS sync threads ([slow](https://discourse.joplinapp.org/t/sync-realy-slow/50621), [iOS](https://discourse.joplinapp.org/t/joplin-mobile-ios-seems-unable-to-sync-correctly/50565), titles only). An older, detailed account of Android sync breaking ([ctrl.blog, 2022](https://www.ctrl.blog/entry/joplin-notes-sync/)).

### Notesnook
- Four tiers, students discount, export stays free ([pricing](https://notesnook.com/pricing)). Self-host guide for the sync server ([2026 guide](https://fareedwarrad.substack.com/p/how-to-self-host-notesnook-sync-server), title only). New pricing was debated ([Privacy Guides](https://discuss.privacyguides.net/t/what-do-you-think-of-notesnooks-new-pricing-plans/41269.md), title only).
- 2026 changes and main complaints: nv.

### Trilium (TriliumNext)
- 2026: LLM chat in the editor with several cloud providers, permission before tools run, kanban rework, handwriting beta, tablet layout, first stable Android app in 0.108.0 ([releases](https://github.com/TriliumNext/Trilium/releases)).
- Complaints: nv.

### Standard Notes
- Proton bought it in 2024 ([Proton](https://proton.me/es-es/blog/proton-standard-notes-join-forces)). Plans ([page](https://standardnotes.com/plans)).
- Complaint: users asked if it is dead; no app releases for months; staff said they could give no timelines ([issue, 2025](https://github.com/standardnotes/forum/issues/3906)). No newer state found: nv.

### Capacities
- Seven people; 2026 shipped recurring tasks, CalDAV, PDF annotation, Mobile 2.0, AI providers ([roadmap](https://capacities.io/whats-next)). Bootstrapped and profitable; moving to offline-first took months; onboarding is hard because of its data model ([company post](https://capacities.io/blog/challenges)). Prices; offline claims conflict ([Costbench](https://www.costbench.com/software/note-taking/capacities/)).
- Main user complaints: nv.

### Tana
- March: old product renamed "Outliner"; a new Tana for teams and meetings comes separately ([company](https://outliner.tana.inc/blog/the-next-chapter-for-tana)). $25M round ([tech.eu, 2025](https://tech.eu/2025/02/03/tana-raises-25m-for-ai-embedded-workflow-platform/)).
- Complaints: poor mobile, complex tags, duplicate contacts, old product now second ([user essay](https://fourhourfreedom.substack.com/p/tana-changed-i-havent-decided-what)).

### Reflect
- July: rebuilt as Reflect Open, MIT, plain Markdown, iCloud or Git, own AI keys, private notes blocked from AI. The old app stays ([company](https://reflect.app/blog/reflect-open)).
- Complaints: nv.

### Heptabase
- 2026: AI agent, open models, wide MCP support, more exports ([changelog](https://wiki.heptabase.com/changelog)). Funding about $2.2M ([CB Insights](https://www.cbinsights.com/company/heptabase/financials)). AI credit packaging changed in August ([tracker](https://usagepricing.com/blueprint/activity/heptabase-2026-08-28-packaging), title only).
- Complaints and offline behaviour: nv.

### Notion
- November: new free personal accounts capped at 5,000 blocks and 512 MB. Users feel "free forever" was broken and dislike the AI push ([Fast Company, 7 December](https://www.fastcompany.com/91654035/notions-ai-pivot-is-alienating-the-users-who-made-it-popular?partner=rss)). The pricing page says a solo free workspace has no block limit, so the two sources conflict ([pricing](https://www.notion.com/en-gb/pricing)).
- Offline is partial: first 50 database rows, sub-pages marked one by one, per device ([help](https://www.notion.com/help/guides/working-offline-in-notion-everything-you-need-to-know)).

### Day One
- March: Premium renamed Silver ($49.99); Gold ($74.99) adds AI. Free tier has export and end-to-end encryption, one photo per entry ([pricing guide](https://dayoneapp.com/guides/premium-subscription/day-one-pricing-features-guide/)). Shared journals since 2024 ([9to5Mac](https://9to5mac.com/2024/01/23/day-one-adds-shared-journals-feature/), title only). May: easier import from Apple Journal ([9to5Mac](https://9to5mac.com/2026/05/12/day-one-now-makes-it-easier-to-apple-journal-users-to-upgrade/), title only).
- Complaints: sync behind a subscription, price, occasional sync errors, unease after the purchase ([review roundup](https://unstar.app/blog/day-one-journey-reflectly-stoic-finch-journaling-apps-ranked-2026)).

### Journey
- Version 6 added a chat companion, "Pal". Prices and maker ([App Store](https://apps.apple.com/gb/app/id1300202543)).
- Complaints: sync failures, missing entries, platform differences ([roundup](https://unstar.app/blog/day-one-journey-reflectly-stoic-finch-journaling-apps-ranked-2026)).

### Apple Journal
- iOS 27: streak settings, visible iCloud sync status, more attachments, new prompts ([9to5Mac](https://9to5mac.com/2026/06/11/heres-everything-new-for-journal-in-ios-27/)).
- Export is PDF ([Apple guide](https://support.apple.com/guide/journal/dev883fc2329/mac)).
- Complaints: sync and lost-entry threads ([sync](https://discussions.apple.com/thread/256285290), [lost after restore](https://discussions-jp-prz.apple.com/thread/256091158), titles only).
- Related: Google's Pixel Journal added a ZIP export with HTML text in November ([9to5Google](https://9to5google.com/2026/11/16/pixel-journal-recorder-export/)).

### SilverBullet
- 3.0: themes, semantic search, MCP endpoint (off by default), publish command, two breaking changes ([changelog](https://docs.silverbullet.md/CHANGELOG)).
- Complaints: logouts, doubt whether edits synced, reload loops, long re-indexing ([forum, January](https://community.silverbullet.md/t/reliability-concerns/3788)).

### Zettlr
- 4.6 (June) and 4.8 (September); an AI usage policy for contributors; no 2026 post about mobile ([blog](https://www.zettlr.com/blog)).
- Complaints: nv.

### Org-mode on mobile
- Orgzly Revived is a community fork; original Orgzly stopped. 1.2k stars, 341 open issues ([GitHub](https://github.com/orgzly-revived/orgzly-android-revived)).
- The usual sync route is Syncthing ([how-to](https://elis.nu/blog/2021/08/mobile-org-mode-use-with-orgzly-and-syncthing/), title only). Syncthing's official Android app was discontinued ([forum](https://forum.syncthing.net/t/discontinuing-syncthing-android/23002/6), title only). The main fork changed maintainer in January 2026 ([forum](https://forum.syncthing.net/t/does-anyone-know-why-syncthing-fork-is-no-longer-available-on-github/25661?page=12)).

### Typst-based tools
- Typst web app: cloud, data in Germany, free plan with live collaboration, Git sync on Pro. The compiler is open source ([pricing](https://typst.app/pricing/)).
- tinymist: the Typst language service; it is not a notes app ([GitHub](https://github.com/Myriad-Dreamin/tinymist), not fetched today). There is now a tinymist plugin for Obsidian ([forum](https://forum.obsidian.md/t/plugin-tinymist-a-proper-typst-writing-environment-for-obsidian/119110.md), title only).
- InkyCap: introduced June 2026, about 3,000 notes handled quickly ([Typst forum](https://forum.typst.app/t/pkm-application-based-on-typst-inkycap/9169)). Licence, git sync, journal, agenda, no mobile, no generative AI: [README](https://codeberg.org/InkyCap/app), from the repo note of 15 December.
- Typtic: a Typst editor for iOS and Android ([forum](https://forum.typst.app/t/typtic-a-typst-editor-for-ios-and-android/9464), title only).
- Note packages also exist, such as [basalt-lib](https://typst.app/universe/package/basalt-lib) (title only).

### Newcomers and exits
- Tolaria: files plus git, MCP, "AI-first" ([README](https://raw.githubusercontent.com/refactoringhq/tolaria/HEAD/README.md)). Well received on [Hacker News](https://hn.svelte.dev/item/47882697).
- anarlog: meeting notes without a bot, local transcription on some Macs, about 9.6k stars ([GitHub](https://github.com/fastrepl/anarlog)).
- outl: Markdown plus a tree CRDT, device-to-device, LAN discovery ([design](https://outl.app/sync)).
- Very small P2P Markdown projects: [vellum](https://github.com/andymitch/vellum), [PeerNotes](https://github.com/Hemant5harma/PeerNotes) (titles only).
- Exit: Mem went read-only on 18 December and closes on 15 January 2027 ([export guide](https://dev.to/shripathy/mem-is-shutting-down-how-to-export-your-notes-before-15-january-2a0l)).

---

## 3. Where Anthorum is truly different

| Claim | Who else has it | Verdict |
|---|---|---|
| Typst files as the store | InkyCap ([forum](https://forum.typst.app/t/pkm-application-based-on-typst-inkycap/9169)), desktop only | Not unique on desktop. Typst notes on phones: I found no other notes app (Typtic is an editor). |
| Device sync without internet | Anytype own devices ([community](https://community.anytype.io/t/enabling-local-first-collaboration-beyond-the-lan/31044)), outl ([design](https://outl.app/sync)), Syncthing setups | Not unique as a feature. Rare together with plain files, a journal and Android. |
| Also plain-file sync to your own server | Many (Joplin, SilverBullet, Obsidian plugins) | Not unique. |
| Family tree, people and places pages beside a journal | None found in the products above | Likely unique. "Not found" is not proof. |
| Family, research and lab in one app | Anytype and Notion serve several audiences with shared spaces; eLabFTW serves labs only ([site](https://elabftw.net/)) | No product found that targets all three. Inference: this is a positioning risk as much as a strength. |
| One format from phone note to thesis PDF | InkyCap (no mobile) | The clearest difference. |
| AGPL, local AI, MCP | Logseq, AppFlowy, SiYuan, Tolaria; MCP also in Joplin, SilverBullet, Heptabase, Anytype | Table stakes now. |

Two cautions:
- The README says iOS is a test host, not a release platform. So "old iPads" is not yet a public claim.
- The changelog shows Android P2P sync broke once after the app rename (`CHANGELOG.md`, local repository). This is the part that must stay tested.

---

## 4. Ten practices worth adopting

| # | Practice | From | Link | Why for Anthorum (inference) |
|---|---|---|---|---|
| 1 | Automatic scan of every extension version; pull failures from search | Obsidian | [blog](https://obsidian.md/blog/future-of-plugins/) | One person cannot review by hand. |
| 2 | Settings written crash-safe, with backup and auto-restore; a privacy mode must never reset to "online" | Anytype | [post-mortem](https://community.anytype.io/t/port-mortem-local-only-mode-and-sync-bug/30158) | Cheap and protects trust. |
| 3 | AI off by default, with a clear local-model choice | Joplin | [news](https://joplinapp.org/rss) | Family users and research data. |
| 4 | A "private" mark that blocks a note from AI | Reflect Open | [post](https://reflect.app/blog/reflect-open) | Simple rule a family can understand. |
| 5 | Ask before an AI tool runs | Trilium | [releases](https://github.com/TriliumNext/Trilium/releases) | Agents can write to the vault. |
| 6 | Visible sync status on each entry or screen | Apple Journal | [9to5Mac](https://9to5mac.com/2026/06/11/heres-everything-new-for-journal-in-ios-27/) | "Did it arrive?" is a top doubt ([SilverBullet users](https://community.silverbullet.md/t/reliability-concerns/3788)). |
| 7 | Quick capture and voice capture one tap from the home screen | Obsidian 1.16 | [changelog](https://obsidian.md/changelog/) | Journals live on capture. |
| 8 | Gentle prompts and optional weekly (not only daily) rhythm | Apple Journal | [9to5Mac](https://9to5mac.com/2026/06/11/heres-everything-new-for-journal-in-ios-27/) | Less guilt, more return. |
| 9 | Export report that lists what could not be exported; full export free | Mem, Notesnook | [Mem guide](https://dev.to/shripathy/mem-is-shutting-down-how-to-export-your-notes-before-15-january-2a0l), [Notesnook](https://notesnook.com/pricing) | Shows the user they can leave. Also use it for import. |
| 10 | A maintenance screen that lists broken links and sync conflicts | SilverBullet 3.0 | [changelog](https://docs.silverbullet.md/CHANGELOG) | Turns silent damage into a visible task. |

---

## 5. Ten mistakes to avoid

| # | Mistake | Evidence |
|---|---|---|
| 1 | Change the storage model late | Logseq's database move split the product; users object to losing plain files ([split](https://logseq.io/p/e3YDyX5AYr), [HN](https://news.ycombinator.com/item?id=48896229)). |
| 2 | A long rewrite while the old app stalls | Logseq still beta, data loss possible ([GitHub](https://github.com/logseq/logseq)). |
| 3 | A second product that forces relearning | Anytwo ([user](https://community.anytype.io/t/why-im-leaving-anytype/31297)); Tana's old product now second ([essay](https://fourhourfreedom.substack.com/p/tana-changed-i-havent-decided-what)). |
| 4 | Sync that loses or duplicates text | Obsidian Sync threads ([duplicates](https://forum.obsidian.md/t/obsidian-sync-incorrectly-duplicates-sections-of-files/94732?page=6), [overwrites](https://forum.obsidian.md/t/obsidian-sync-on-iphone-overwrites-newer-data-causing-data-loss/85214?page=3)); Journey missing entries ([roundup](https://unstar.app/blog/day-one-journey-reflectly-stoic-finch-journaling-apps-ranked-2026)). |
| 5 | Break old clients on a server update | AFFiNE 0.27 ([Elestio](https://blog.elest.io/affine-0-27-new-importers-calendar-view-and-a-sync-warning/)). SilverBullet 3.0 also broke script rules and a server mode ([changelog](https://docs.silverbullet.md/CHANGELOG)). |
| 6 | An open marketplace with no capacity to review | Obsidian queue and five-fold growth ([blog](https://obsidian.md/blog/future-of-plugins/), [numbers](https://fourweekmba.com/ai-obsidian-plugins-grew-4-3x-ai-took-14-9-of-new-downloads/)). |
| 7 | Render synced content with full system power | SiYuan code execution from a synced note ([CERT.hr](https://cve.cert.hr/cve/CVE-2026-39846)). This applies to any app with sharing, extensions or a web view. |
| 8 | Take away what was free | Notion's caps ([Fast Company](https://www.fastcompany.com/91654035/notions-ai-pivot-is-alienating-the-users-who-made-it-popular?partner=rss)); Anytype storage cut ([thread](https://community.anytype.io/t/balderton-capital-vcware-and-anytype-s-future/29542)). |
| 9 | Put AI ahead of the core | Notion and Anytype users (links above); a Joplin user's worry ([forum](https://discourse.joplinapp.org/t/is-joplin-ok/50447)). |
| 10 | Go silent | Standard Notes "is it dead?" ([issue](https://github.com/standardnotes/forum/issues/3906)). Mem closing shows why exit paths matter ([guide](https://dev.to/shripathy/mem-is-shutting-down-how-to-export-your-notes-before-15-january-2a0l)). |

Feature sprawl is the risk behind several of these. Anthorum already lists journal, tasks, boards, Gantt, whiteboard, family tree, flashcards, habits, book import, extensions and AI (task brief). Inference: for one developer this is the largest risk in the list. Each feature must survive sync, five platforms and a non-technical user.

---

## 6. Family users versus enthusiasts

I found no reliable data on family adoption for any product. The split below is inference from product design.

| Reaches ordinary people | Why (inference) | Evidence for the design fact |
|---|---|---|
| Apple Journal | Already installed; one job; prompts | [9to5Mac](https://9to5mac.com/2026/06/11/heres-everything-new-for-journal-in-ios-27/) |
| Day One | One job; free start; photos; printed books; shared journals | [pricing](https://dayoneapp.com/guides/premium-subscription/day-one-pricing-features-guide/) |
| Journey | One job; same idea on each platform | [App Store](https://apps.apple.com/gb/app/id1300202543) |
| Notion (mostly work and study) | Templates and shared links; over 100M users in 2024 | [Fast Company](https://www.fastcompany.com/91654035/notions-ai-pivot-is-alienating-the-users-who-made-it-popular?partner=rss) |

| Stays with enthusiasts | Why (inference) | Evidence |
|---|---|---|
| Obsidian (large, but self-built) | User must design a system | [beginner patterns](https://forum.obsidian.md/t/observed-beginner-failure-patterns-proposal-minimal-mode-onboarding/111825) |
| Logseq, Org, Trilium, SilverBullet, SiYuan | Outliner syntax, servers, scripts | section 2 |
| Tana, Capacities, Anytype | A new data model to learn | [Capacities](https://capacities.io/blog/challenges), [Anytype](https://amoymedia.com/articles/anytype-review), [Tana user](https://fourhourfreedom.substack.com/p/tana-changed-i-havent-decided-what) |
| Zettlr, InkyCap, Typst web | Academic writing | section 2 |

Lesson (inference): family members need a different front door from the researcher. One screen: today's page, add photo or voice, see what others shared. No files, packages, sync settings or markup unless asked. The same vault under it.

---

## 7. Gaps a small local-first app could own in late 2026

All of these are inference. Each needs a short user test.

1. **Private family journal with no cloud account.** Journals that ordinary people use sync through a company cloud, often paid (Day One, Journey, Apple). Open P2P tools are for technical people (outl, vellum). Own it: pair two phones by QR code, works on home Wi-Fi.
2. **One family across Apple and Android.** Apple Journal is Apple only ([guide](https://support.apple.com/guide/journal/dev883fc2329/mac)). Anthorum needs real iOS releases to claim this. Today it cannot.
3. **The family memory that outlives the app.** People, places, family tree and journal in plain files, plus a printed yearbook as PDF. Typst is strong at print. Day One sells book printing, so people want books ([guide](https://dayoneapp.com/guides/premium-subscription/day-one-pricing-features-guide/)).
4. **Phone-to-thesis for researchers.** Capture on Android, cite, compile to PDF, offline. InkyCap has no mobile. Typst's web app is a cloud service.
5. **Small-lab notebook without a server.** eLabFTW is the known open choice and is a server product ([site](https://elabftw.net/)). A folder-based lab log with dated, revision-kept entries and PDF export could serve a few people. Warning: regulated labs need signing and audit trails; do not promise that.
6. **A safe landing place for the displaced.** Mem users now, Logseq file users, Notion free users. Import with a report of what was lost.
7. **Agent-readable, human-approved memory.** MCP is common now. Proposals that a person accepts or rejects are less common. The repo's own research already names this.

Suggested order (inference): first make one story work end to end for a non-technical person (pair, write, see each other's entries, never lose one). Then thesis. Treat the lab as a later test, not a third product.

## Main limits of this report

- No hands-on testing. No Reddit pages were read directly.
- Licences, stars and team size marked nv were not checked today.
- AFFiNE, SiYuan, Trilium, Notesnook, Heptabase, Zettlr complaints are thin or missing.
- Table cells for platforms and licences without a section link rest on general knowledge and are marked nv where not confirmed.
