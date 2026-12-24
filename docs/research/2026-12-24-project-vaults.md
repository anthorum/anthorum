# A project in its own vault, shared with a designer, a client or students (2026-12-24)

Owner, 2026-12-24: notes for a freelance job start in the main vault. Later the project is big, clutters the vault and has to be shared: a designer edits, a client sees a few notes or the task board, students get class materials. Research it and plan how it can be done. Read from the public pages below; nothing was installed and no code was copied. Tasks: tracker section PV.

## What others do

| Tool | Move a project out | Share a part | People without the app | Licence |
|---|---|---|---|---|
| Obsidian (core) | no; asked for ([move a file with all its links](https://forum.obsidian.md/t/vault-spliter-recurisive-move/119123), [share a folder, also with non-users](https://forum.obsidian.md/t/obsidian-sync-native-file-and-folder-sharing-for-obsidian-and-non-obsidian-users/108755)) | no | Obsidian Publish (paid) | closed |
| [Vault Transfer](https://github.com/imaginaryprogramming/obsidian-vault-transfer) (Obsidian plugin) | copies a note or folder into another vault and leaves a link; attachments only when linked; desktop only, target typed as a path, last update about two years ago | no | no | GPL-3.0 |
| [Relay](https://system3.md/) (Obsidian plugin) | no | one folder of the vault, live, through its cloud; free up to 3 people | no | service |
| [Rootr Sync](https://forum.obsidian.md/t/rootr-sync-share-one-folder-of-your-vault-with-your-team-and-with-claude-chatgpt/116378) (Obsidian plugin) | no | a folder or a tag goes to a hosted workspace | read and edit in a browser, but edits do not come back, links are not converted, pictures are not uploaded | plugin MIT, service closed |
| [Anytype](https://doc.anytype.io/anytype-docs/getting-started/collaboration) | no move between spaces (advice: import into a new space) | whole space only; roles viewer, editor, admin, owner; invite by link or QR with approval | web publishing of one object | source-available |
| [Notion](https://www.notion.com/help/sharing-and-permissions) | page moves freely (one cloud) | any page to a guest: view, comment, edit; a filtered board is a linked view on a shared page | link for anyone, with an end date | closed, cloud |
| [Digital Garden](https://github.com/oleeskild/obsidian-digital-garden), [Quartz](https://quartz.jzhao.xyz/features/private-pages) | no | a flag on each note says publish | a static website; a link to an unpublished note is a dead page | MIT |
| GitHub Classroom | - | - | [closed on 28 August 2026](https://docs.github.com/en/education/manage-coursework-with-github-classroom/get-started-with-github-classroom/about-github-classroom) | - |

## What we have (checked in main, 2026-12-24)

| Need | Today | Where |
|---|---|---|
| Move a project to its own vault | missing | - |
| A reader sees chosen notes, read-only, with own comments | works: `.anthorumshare`, file or direct link, password per share | `docs/sharing.md`, `packages/anthorum_core/lib/src/share.dart` |
| Choose the notes | the record takes tags, kinds, id prefixes, paths and boards; the editor offers tags only | `lib/widgets/share_sheets.dart` |
| Links to private notes | become plain text in the share, so no private title leaves | `docs/sharing.md`, What leaves |
| Several people edit | group space: two-way, changes travel as files; the app starts it empty, the core can start from files already there (`createGroupSpace`) | `packages/anthorum_core/lib/src/group_space.dart`, `lib/group_spaces.dart` |
| Feedback comes back | review package | `docs/sharing.md`, Review back |
| Main vault reads another vault | planned: EV.3, links SR.9 | tracker |
| Website for people without the app | planned: ID.7 | tracker |
| Course with private preparation | planned: RV.2 | tracker |

## Took and left

- Took from Vault Transfer: the move leaves a link behind, and files the notes use go with them. Left: copying without removing the original, typing a path, desktop only.
- Took from the Obsidian requests: move a note together with what it links to (as a preview the owner confirms), and view, comment and edit as the three rights, with a way to end a share.
- Took from Anytype: one space per project with a role per member, invite by link or QR. Left: all or nothing; we keep shares inside the project vault for readers who see only a part.
- Took from Notion: a client sees one board through a saved view, not the whole table.
- Took from Digital Garden and Quartz: a flag on the note. Ours is the opposite guard, `share: never` (RV.2), because selection by rule already exists. Left: dead links; ours become text.
- Left: any hosted service in the middle (Relay, Rootr). Sync stays between devices.
- GitHub Classroom is closed, so class materials go out as a plain repository or a website (ID.7), never through Classroom.

## Shape: one project vault, three kinds of reader

A project that outgrows the main vault becomes its own vault. Everything else is what we already have, pointed at that vault.

| Reader | Gets | Built from |
|---|---|---|
| Owner | the project vault among the connected vaults, found by search from the main vault; opens it to edit | EV.3, SR.9, PV.1, PV.2 |
| Designer (edits) | the whole project vault as a group space, by invite | group space, PV.4, later LV.6 |
| Client (reads a part) | a share made inside the project vault: notes picked by hand or folder, or one board; comments come back as a review | shares, PV.3 |
| Students | the course vault's `materials/` as a share and as a website; `prep/` never leaves | RV.2, ID.7, PV.5 |
| Anyone without Anthorum | a web page, or a PDF of the selection | ID.7, PV.5 |

The move itself (PV.1): the selection is the project page, the notes and tasks that name the project, its boards and the files they use. The owner sees the list first and can add or drop notes. Then: backup, copy, compare every file, and only then remove from the main vault. A link to the project stays in the main vault; links between the two vaults become cross-vault links (SR.9), which a share turns into text as today. One step puts everything back.

Gaps this closes: no tool above moves a project out and keeps its links; none gives edit, read-a-part and public from the same local files without a service in the middle.

## How it fits the app as one system

No new kind of thing is added. A project is always notes around a project page; only where it lives and who reaches it changes. Each step is one action, and each can be undone.

| Step | Where the project lives | Who reaches it | Part of the app |
|---|---|---|---|
| 1. Notes | main vault, loose notes | owner's devices | notes, sync |
| 2. Project | main vault, a project page with its notes, tasks and board | owner's devices | Projects |
| 3. Own vault | a vault of its own, listed under Projects as a connected vault; search and links still find it | owner's devices, chosen per device | PV.1, PV.2, EV.3, SR.6, SR.9 |
| 4. Shared | the same vault | editors by invite (group space); readers by a share of a part; everyone by a web page | PV.3 to PV.5, group spaces, shares, ID.7 |

- Vault: the unit that syncs and the unit that has members. That is why sharing with editors starts at step 3: an invited person gets a whole vault, never a corner of the main one.
- Connected vault (EV.3): how the main vault sees a project vault, a course pack, the contact book and the archive, all in the same list and the same search.
- Share: a read-only cut of any vault, the main one or a project vault. The client and the students are share readers.
- Group space: a vault with more than one member. A project vault becomes one on the first invite (PV.4).
- Sync: between the owner's devices as for every vault (SR.6 picks which device holds which vault); between members by the group space carriers (GW.2), later live (LV.6).
- A course is the same four steps: step 3 is the course vault, step 4 is `materials/` shared and published (RV.2).

## Open choice

How the owner edits a moved project: open it as its own vault (recommended: EV.3 keeps the main vault from writing into other vaults), or edit it from inside the main vault (needs a writing connection, which EV.3 rules out today).
