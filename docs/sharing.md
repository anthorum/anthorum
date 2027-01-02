# Sharing: shares and `.anthorumshare` packages

Before 0.49.1 the files were called `.tylogshare`, `.tylogsync` and `.tylogreview`; the app still opens them.

**Status: file shares, live updates, review back and group spaces are in the app.** Core (record, exporter, package parser, shared-space install) is in `packages/anthorum_core/lib/src/share.dart`, with CLI `anthorum share-build <vault> <id> <out.anthorumshare> [--recipient age1…] [--passphrase P]` (with the password checkbox on and no recipient, a passphrase is generated and printed; `--passphrase -` reads it from standard input, and spaces at its ends are left out; the two ways to lock can't be mixed) and `anthorum share-open <file> <space-dir> [--identity FILE] [--passphrase P]`; App (`lib/share_spaces.dart`, `lib/widgets/share_sheets.dart`): More → Boxes → a box → **Send some pages** lists shares, offers "Share the family tree" when family-tree notes exist, edits a share (name, From, tag, Passphrase, Living people in full, "What leaves" preview) and sends the file through the system share sheet, showing the generated passphrase once; Boxes → "Open an invitation or a file someone sent" opens a `.anthorumshare`, asks for the passphrase when it is locked and opens the shared space. Android "Open with Anthorum" works; live updates over P2P are in (see Live updates); device tests and background timing follow. Plan and the owner's seven choices: tracker section "Sharing as packages" in `docs/plans/activity-plan.md` (SH.1–SH.19); decision record openlabtwin 0056.

A **share** is a named selection of box content that other people open in Anthorum: the family tree for relatives, a board, a project, class materials. The owner keeps one share record; Anthorum builds a package from it and delivers it as a file, over P2P, or (later) through Nextcloud. Recipients get a separate read-only space and can add their own notes beside the shared ones.

## Share record

`_system/shares/<id>.json`, one per share, app-owned, synced with the owner's box. `id` matches `[a-z0-9][a-z0-9-]{0,63}`.

```json
{
  "schema": 1,
  "id": "family-tree",
  "name": "Family tree",
  "from": "Ana",
  "select": { "tags": ["family-tree"], "kinds": [], "idPrefixes": ["family-"], "paths": [] },
  "boards": ["family-tree"],
  "ontologies": ["family"],
  "fields": { "drop": [] },
  "living": "full",
  "password": true,
  "deliveries": ["file", "p2p"],
  "sync": "wifi-charging",
  "version": 3,
  "builtAt": "2026-12-15T10:00:00Z"
}
```

- `from`: the owner's name as recipients see it ("Shared by Ana"); written into the package's `owner`.
- `select`: a note is in the share when it matches any listed tag, kind, id prefix or vault-path prefix. Rules, not a hand-picked list, so a person added later joins the next version.
- `boards` and `ontologies`: board ids and ontology pack ids the notes need to draw (the family board needs the `family` ontology).
- `fields.drop`: header properties removed from every shared note (for example `email`), in every spelling of the name: case, spaces, `-` and `_` make no difference.
- `living`: `full` or `limited`. `limited` keeps only the title, `born` year, `parents`, `adoptive_parents`, `spouse` and `partners` (their dates cut to the year) of a person with no `died` and drops the body. The UI default is `full` for a share whose selection is family notes and `limited` for others; the owner switches it per share.
- `password`: the per-share checkbox. `true` encrypts packages (see Encryption). `false` sends them in the clear, for any content, and `share-build` then refuses `--recipient` and `--passphrase` instead of writing an open file. Anthorum never blocks either; when person or family notes would leave without a password, or go to GitHub or a public link, the preview warns and asks to confirm.
- `deliveries`: any of `file`, `p2p`, `nextcloud`, `github`.
- `sync`: default timing of live deliveries on the recipient's phone: `wifi-charging` (default), `wifi`, `live`, `manual`. Pull to refresh always syncs at once.
- `version`: increases by one each build; recipients keep the newest.

## What leaves

The exporter reads the box and never writes it. For every selected note:

1. Links (`#anthorum.ref-note`, `#anthorum.link`) to a note outside the share become their label text, so a recipient never sees a private title.
2. `fields.drop` properties and, under `limited`, the living-person rule are applied to the header; the body's `key:: value` lines of a dropped property go too, wherever they stand, also indented ones and ones in code.
3. Attachments under `assets/` that the notes still use after steps 1 and 2 travel with them, and so do pictures shown with a plain `image("…")` call; nothing else from `assets/` does. A name in a comment, in raw text or in an unused string is no use. A photo of a removed property or body stays home.

The preview is made from the package itself, and Send file and Live updates wait until it shows the tags and switches as they are now. Send file makes the preview once more: when the list differs from the one shown, the sheet shows the new one and waits for the next tap. It lists every file, the counts removed by each rule, and the warnings above; check that list before you send. The package is deterministic for the same box content, record, owner identity, version and build time.

## Package format

A `.anthorumshare` is a ZIP (or an age file wrapping that ZIP, see Encryption) with `manifest.json`:

```json
{
  "schema": 2,
  "kind": "share",
  "id": "family-tree",
  "name": "Family tree",
  "version": 3,
  "owner": "<display name the owner chose>",
  "ownerId": "<32 hex, random per owner vault, from _system/shares/owner.json>",
  "mode": "read-only",
  "builtAt": "2026-12-15T10:00:00Z",
  "open": "boards/family-tree",
  "requires": { "builtin": ["family"] },
  "files": [
    { "path": "notes/records/person/family-a.typ", "sha256": "<64 hex>" },
    { "path": "_system/settings/ontology/family.json", "sha256": "<64 hex>" }
  ]
}
```

- Paths are vault-relative and keep their place (`notes/…`, `projects/…`, `assets/…`, `daily/…`, board and ontology settings under `_system/settings/`). Every non-directory entry except the manifest is listed with its SHA-256; unsafe, missing, unlisted or mismatched files reject the package, as for `.anthorumpack`.
- `open`: what the recipient sees first (a board or a note path).
- `requires.builtin` (optional): the extensions the recipient needs, worked out from the shared notes the same way an older box's extensions are (people with family fields ask for `family`, papers for `research`). Installing switches them on in the shared space only; ids the app does not know are skipped.
- Optional `view/index.html` and `view/<name>.pdf`: a static snapshot for anyone without Anthorum. They are listed like any file and never installed into the space.
- Schema 1 packs (`.anthorumpack`) are unchanged; a schema 2 manifest with `kind: share` is only accepted by the share importer.

## Recipient side

Opening a package creates or updates a **shared space**: its own app-local box, listed under Boxes with "From <owner> · you can only read it" under its name, with `_system/share.json` recording the share id, owner, version and the installed file hashes.

- **Read-only**: notes from the package cannot be edited (the editor shows the read-only bar with "shared by <owner> · read-only"). A newer version replaces only files whose bytes still match what was installed, and removes files the owner dropped. An update that was stopped halfway is finished by the next one. Pages that stay old after an update stopped in version 0.50.1 or earlier: copy your notes under `mine/` to another box, delete the shared space and open the share again.
- **Own comments**: the recipient writes notes under `mine/` in the shared space. They link to shared notes, are never touched by an update, and never go back to the owner.
- An older or equal version is refused with a message; a package with the same id from a different `ownerId` opens as a different space.

## Encryption

Packages with `password: true` are [age](https://age-encryption.org/v1) files around the ZIP (`packages/anthorum_core/lib/src/age.dart`, Anthorum's own implementation of age's X25519 and scrypt recipients; files open with the official `age`/`rage` tools and the other way round):

- All recipients paired over P2P: encrypted to those devices' age X25519 recipients (`age1…`), exchanged during pairing. Nothing to type.
- Anyone else: an age passphrase (scrypt, work factor 2^15 so a phone opens it in a second or two; a file that asks for more than 2^18, 256 MiB, is refused). Anthorum generates one that is easy to read aloud (`kebu-trax-mipo-dwen-safy`, about 90 bits) and shows it once.
- age allows a passphrase only on its own, so one file is either for paired devices or for a passphrase; a share sent to both kinds of recipient makes one file of each.

The identity (private key) stays in the OS keystore, never in a box or package.

## Deliveries

| Delivery | Owner side | Recipient side |
| --- | --- | --- |
| File | Share sheet / save dialog with the `.anthorumshare` file | Android: "Open with Anthorum" (VIEW filter on `application/octet-stream`, the type messengers give it) or "Share to Anthorum"; Anthorum recognises the file by its `.anthorumshare` name, an age header, or its manifest when a messenger renamed it, and opens it instead of offering to attach it; a tapped Invitation or Changes of a shared box (`.anthorumsync`) is recognised by its manifest the same way. Desktop: double-click opens Anthorum (`lib/open_requests.dart`): `.anthorumshare` and `.anthorumsync` alike; macOS declares the `org.anthorum.share` type and passes Finder's files over `org.anthorum.app/open`; Windows registers both for the user (HKCU) on start, pointing at the single-file exe, and a second start drops the path into `%LOCALAPPDATA%\Anthorum\open-inbox` for the running app; Linux AppImage declares `application/x-anthorumshare` (registered by AppImage integration tools) and takes the path as an argument; when Anthorum already runs (one copy per session, GApplication), the second start hands the path to it and the runner passes it over `org.anthorum.app/open` as on macOS. Boxes → Open an invitation or a file someone sent works everywhere; iOS later. The same ways in take a PDF or an e-book, which opens for reading (`lib/import/readable_files.dart` lists the types; Windows and macOS offer Anthorum under Open with and keep the default) |
| P2P (live updates) | The owner's device serves the share's newest package over the existing iroh link (see Live updates) | Asks for the version and installs only a newer package, the same way as opening a file |
| Nextcloud (phase 3) | Package uploaded to a per-share folder; with `password: false` a warning for person notes | Pulls the newest package |
| GitHub (phase 3) | Package as a release asset | As the pack update channel |

## Live updates

A file is a snapshot; live updates keep a shared space current without sending files again (`lib/p2p/live_share.dart`, `P2pService`).

- **Invite**: in the Share editor, Live updates shows a one-time code (the P2P pairing code, single use, 10 minutes). The owner sends it, for example in the chat where the file went. On the recipient's device, the shared space's Shares sheet offers Get live updates; pasting the code pairs the two devices for this share only.
- **What a recipient reaches**: recipients are kept under the box's `shareRecipients` in `vaults.json`, never under `peers`, with their own keystore secret. On the owner's P2P server they reach only `GET`/`HEAD /tylog-share/<id>` for their shares; the box, the notify hook and other shares answer 403. The share's editor lists them; a tap on a name removes that one device, and its code no longer works. They are not sync peers and nothing goes back to the owner, except screenshots when the owner turns on Family AI below.
- **Serving**: the owner's device keeps the newest package in `.anthorum/shares-out/` (device-local, never synced) with a digest of its content. When a recipient asks, the owner's device rebuilds the package from the current notes; a changed digest becomes the next version, an unchanged one is served as it is, and within a minute nothing is built again for the same notes, rules and boards. `HEAD` answers the version in `x-tylog-share-version`, so a check costs one small request. The tunnel is encrypted, so live packages travel unlocked.
- **Fetching**: the recipient asks when the shared space opens and from Shares → Check for updates; a newer version is downloaded and installed with the same rules as a file (edited files and `mine/` stay). The P2P node on the recipient runs only for the check. Messages there name the share's "From", or the computer when it is empty; a device that was taken off is told that it may no longer get this share.
- **Both online**: the owner's app must be running with the box open for a check to reach it; otherwise the recipient keeps the version it has and tries again next time. Background checks on Wi-Fi and charging (the `sync` default) are SH.14.

This replaces the earlier idea of serving the shared space as a box synced by the engine: one package endpoint needs no second box served, no read-only sync mode and no change to the engine. Only share recipients are limited, through `shareAccess`.

## Family AI (screenshots read on the owner's machine)

Decision 0059. The share editor's "Read their pictures and recordings" switch (`"ai_help": ["screenshots"]` in the share record, off by default) lets that share's live recipients `PUT /tylog-drop/<share>/<file>` a picture (PNG, JPEG, WebP, HEIC) or a recording (M4A, AAC, MP3, WAV, OGG, Opus, FLAC) of up to 20 MB, at most 100 waiting per recipient, to the owner's device. The phone sends it under a plain name with six characters of its checksum, and keeps a copy in the space. It lands in `_system/drops/<share>/<recipient>/` and syncs to the machine with the AI server, where `tool/drop_worker.py` reads it with `tasks.screenshots` and that machine's own key and writes a note to `_system/drops-out/<share>/<recipient>/` ([Local AI](modules/workers/local-ai.md) does the same with Ollama and deletes the picture afterwards). The recipient's "Check for updates" fetches `GET /tylog-drop/<share>/results` and keeps new notes in the space's `mine/screenshots/`, each showing the file it was made from. `mine/notes-received.json` lists what came back, so a note deleted there stays deleted until its file is sent again; an unchanged "Not read: …" note is replaced when a later try works. A HEIC picture is sent as PNG. A file may take as long as it moves, at least a minute plus a second for each 30 KB. `drop_worker.py` reads pictures only; Local AI reads both. On Android, "Send new screenshots" in the shared space sends screenshots added since it was turned on, on Wi-Fi, at every update check (photo access asked when switched on). Other shares, box peers and every other path answer 403; nothing reaches the owner's own notes.

## Review back

A recipient who reviews (a supervisor reading a thesis share) highlights and comments in the shared space; the notes go to `mine/reviews/` (docs/vault-format.md, Review notes). **Send review back** builds a `.anthorumreview` ZIP with a manifest (`schema 1`, `kind: review`, share id, owner id, reviewer name and id, `builtAt`, file hashes) and only `mine/reviews/*.typ`; nothing else from the space leaves. The owner opens it: it is checked against the owner id, must be newer than the last one from that reviewer and share, and is written to `notes/reviews/from-<reviewerId>-<share>/` (each note's id gets `-from-<reviewerId>-<share>` so it never clashes with the owner's own review note or with the same reader's review of another share). A newer package replaces the older one and removes notes the reviewer dropped; when a file can't be written, the earlier review is put back whole. Nothing in the owner's notes or chapters changes. Record per install: `_system/reviews/from-<reviewerId>-<share>.json`. CLI: `anthorum review-build <space-dir> <out.anthorumreview> <name> <id>`, `anthorum review-open <file.anthorumreview> <vault>`. Code: `packages/anthorum_core/lib/src/review_package.dart`.

In the app (RT.4): the shared space's Shares sheet shows **Send review back** once the reader has marked something; it asks the reader's name once (kept in `mine/reviewer.json`, the id is the name as lowercase letters, digits and dashes, with a short code behind a name in another alphabet) and hands the file to the share sheet or save dialog. The owner opens it with Boxes → **Open an invitation or a file someone sent** (the same entry reads `.anthorumshare` and `.anthorumreview`) while their own box is open. Reading mode's **Review** button (with the count of open marks) lists the owner's own marks and each reviewer's, with Resolve or Reopen per row and Make task (a task on today's page); resolving rewrites only that annotation's line in the note that holds it (`setAnnotationResolved`). Code: `lib/widgets/review_sheet.dart`, `lib/app_mobile/review_flow.dart`, `lib/app_mobile/shares_flow.dart`.

## Group spaces

A group space (GW.1) is a small box that several people edit, for class group work. Shares stay one-way; the group space is the two-way tool. Each member reaches the others with whatever they have: P2P, an offline file, Nextcloud or GitHub (owner's choice 2026-12-15: every transport, picked per member, because not everyone has GitHub or Nextcloud). Every transport carries the same `.anthorumsync` bundle.

- `_system/group.json`: `schema 1`, `id`, `name`, `members` (`id`, `name`, `transports` from `p2p`, `file`, `nextcloud`, `github`). Created by `createGroupSpace`, which takes the files already there as agreed.
- Roles (OV.1): `role` of a member is `owner`, `read` or absent (can edit), `rolesAt` says when the owner last changed one, `knowsRoles` that the member's app knows roles. The person who makes the box owns it; in a record without `rolesAt` the first member does. Of two lists the one with the newer `rolesAt` says the roles, at the same time the list here, and a person who is new in a list can edit. `_system/group/roles.json` keeps the newest roles this device saw: `settleGroupRoles` puts them back when an app up to 0.51.0, which drops unknown fields, wrote the record. Roles count only while every member has `knowsRoles`. Nobody signs the record, so a role keeps friends from mistakes and is no lock.
- Who only reads (OV.4): who only reads cannot invite others. the owner chooses it per person on the sheet of that person (`setGroupRole`), once `rolesOn`. Between two paired devices only the list of people then goes both ways: the reader's device sends no page, the other one takes none (`groupSideOf` in the sync run, `VaultDavServer.mayWrite` answers 405), and a file of changes from a reader is left out. Of the reader's list only what it says of its own person counts (devices, leaving, coming back), whoever leads the sync and also in a file of changes (`GroupSpace.takesFromReader`, `mayPutPeople`, `_syncReadersPeople`). Rights, a new person, names, the devices and leaving of others, the end of the box and the deletion of the list are never taken from it. Of a list that says such a thing only the reader's own news is taken (`GroupSpace.joinReader`), also when this device answers the upload with 405, because the same device leads every sync of a pair. The rest stays on the reader's device, which still gets the news from here, and is taken once an editor's or the owner's device brought the same news. When the list here is gone or broken, the roles last seen decide (`lastGroupSpace`). What a reader changed stays on their device, their pages open without typing under one line that says so, and it counts once they may edit again. The app itself changes no page there either (repairs, changes from a list: `mutateNote` refuses; New page, Record, details and what another app shared, a book too, are refused before anything is written, and the share is kept for a box of their own), and a rename that the other device refuses does not stop the run. A reader sends no invitation: the new person's app would take no page of it. Not covered: a box synced over Nextcloud or GitHub, and a device that carries an editor's changes on for others while its own person only reads.
- Who can comment (BD.5): kept as `role: read` with `comments: true` on the person, so an app from before the mark takes them for someone who only reads, writes the mark back and refuses everything from them. Everything said of who only reads holds here too (pages stay read-only, the reader guard takes no upload, they cannot raise themselves, and the mark counts only as the owner gave it), with one exception: a file of changes from them is taken for their own comment folder, `notes/reviews/from-<member id>.comments/`, and for nothing else (`GroupSpace.takesChange`, `isCommentPath`). **Highlight** and **Comment** in reading mode write there, under their name; everyone else sees the marks on the page as those of a review that came back (**Review**, with Resolve). On the commenter's device the marks of those who edit are shown too, and only their own can be resolved. The comments travel by **direct sync between connected devices**, whichever of the two leads: each takes from a commenter's device only the notes right inside that person's own comment folder (new, changed and deleted), and refuses the rest as from a reader, also a move into or out of that folder (`peerMayChange`, `commentersOf`). They also travel as a file (**Send changes** on the box's page). Through Nextcloud they go like any file, as long as the server lets the commenter write there; Anthorum checks no rights on Nextcloud. Live typing stays off for a commenter. GitHub does not carry them. The mark is no lock for a file: a file says itself who made each change.
- People and devices (OV.2): a person is their `id`, made from the name typed when they first joined; joining with another device, they tap their name in the list instead (`lib/widgets/join_sheet.dart`; the pairing code carries up to 8 people for it). `devices` of a member maps a device's hidden id (`groupDeviceId`, a digest of its network id) to its name; each device writes its own line after a sync (`P2pService`). When someone was last seen is not in the record: it is the time of the last sync on this device, or the date of their last file (`_system/group/seen.json`).
- The end (OV.3): `leftAt` and `backAt` of a member (the later one counts; the entry stays, so no older list brings the person back) and `endedAt` of the record, which only the owner's app writes. The people list ends in **Leave…**, for the owner **Delete for everyone…**: the app writes it, syncs with the connected devices for at most 12 seconds and moves the copy to Recently deleted. On Android a box in a folder picked outside the app cannot go there: it only leaves the list, and its files stay in that folder. An ended box stays on the owner's device while a connected one has not heard it, also when direct sync is off. Without any connected device the question says that nobody is told. Joining again by code writes `backAt`. Everyone else is told when they open the box or it syncs, and chooses to keep their copy or remove it; nothing is deleted on another device by itself.
- `_system/group/state.json`: the last agreed SHA-256 of every file that travels (everything but `_system/`, `_index/`, `outputs/`, dot folders and `build/`, however the first folder is spelled; the group record itself travels). A member's pending changes are the files whose digest differs from it.
- A change: `path`, `base` (digest it was made from, null for new), `digest` (null for deleted), `author`, `at`; `n` when the author makes the very same edit again (2 after A to B, back to A, and to B again); its `id` hashes path, base, digest, author and an `n` above 1, so the same change by two routes is the same id and a repeated edit is a new one. Versions up to 0.50.1 refuse a file with an `n`. `_system/group/applied.json` holds the ids seen; a repeat is skipped.
- `.anthorumsync` ZIP: `manifest.json` (`schema 1`, `kind: anthorumsync`, `space`, `from`, `builtAt`, `changes`) and `files/<path>` for every change that is not a delete (checked against its digest). Building one changes nothing: the changes stay pending until `markGroupBundleSent`, which the app calls once the file was saved or handed to another app, and which keeps the file as `_system/group/last.anthorumsync` on that device.
- Applying: a file still at the change's base takes the new text (or is deleted); a file that already has the new text is only recorded; a file that changed here too keeps both: the incoming text is written as `<name> (from <member>).typ` beside it and listed in `_system/group/conflicts.json`, and that copy never travels back. A delete of a file edited here keeps the edit. The group record is the exception: when two people joined at once, the members of both lists are kept.
- A bundle of another space is refused. Keep the file and send the same file to every member (relaying through a member is later work).

An **invite** (`buildGroupInvite`, manifest `invite: true` and `name`) carries every file of the space as new; `joinGroupSpace` starts an empty box from it (the record exactly as sent), adds the joiner as a member (that edit travels with their first bundle) and keeps their member id in `_system/group/me.json`, which never travels. Nothing under `_system/group/` goes to a connected device: every device keeps its own, and one that has no `me.json` yet asks who the person is when its group sheet opens (`groupMeOrAsk`). Nextcloud carries the folder, except `me.json` and `last.anthorumsync` (`isOwnGroupPath`): two people can sync one shared box through one shared Nextcloud folder, and each stays who they are. So your own second device asks once who you are, as a connected one does; in a box where someone only reads it asks as soon as the box opens, and its pages take no typing until the answer (`groupAsksWho`). When two connected devices both changed `_system/group.json`, the members of both lists are kept (`mergeGroupRecords`). `peekGroupBundle` reads a bundle's space, name and sender without applying it. `groupCopies` lists keep-both copies; `resolveGroupCopy` keeps yours (the copy goes) or takes theirs (its text replaces the file, an edit that travels next time).

In the app (GW.1b): Boxes has one **New box**; sharing is a step on a box, not a second kind. **Share with someone** (`lib/widgets/share_with_sheet.dart`) asks what to share (a box that is a group space goes straight on) and opens the Share page; **A new shared box** there (name, your name) makes an app-storage box with you as the first member. **Add a person** on the page of a box and the same words in that sheet open the Add page. The box becomes a group space where it is: same box, folder and pages (`shareOwnVault`, app storage or a folder). When everyone else has left, the box's page says **Only you** again. The Share page has the code, the connected devices and, for a shared box, **Send invitation**. The files are called Invitation and Changes to people; the type stays `.anthorumsync`. The page of a box (More → Boxes → the box, or the Library's title → **About this box**) has everything about it: its people, my devices and when each was last seen, its backup, and Leave or Delete. In a group space **People** shows who may edit, and for people with no connected device it has **Send changes** (count of pending changes, a `.anthorumsync` to hand to the share sheet or save), and **Send last changes again** (the last file once more, when one was sent). **Kept both** lists the pages two people changed (tap: Keep mine or Take theirs). Boxes → **Open an invitation or a file someone sent** also reads a `.anthorumsync`: changes go into the space they belong to; an invite to a space this device has not joined asks your name and opens it as a new box. The code on a shared box's Share page also carries the box's id (`PairingCode.space`): whatever is open on the other device, the code opens that shared box there, or starts it with the person's name, and connects only the two copies of it (`vaultForCode`). Boxes → **Scan a code** (and **In a box someone shares with me** on the first start page) takes such a code without opening a box first (`addBoxByCode`); a device without a camera asks for the code as text. The code of a box that nobody shares yet has a name and no id: it always gets a new box here, so the open one never becomes one with it, and that box goes again when the two did not connect. In the list of boxes a tap opens the box; the very first tap shows its page instead, later the page is behind the row's **About** button. A shared box takes no code that names another box; a code without an id (versions up to 0.51.0) works only when the box names are equal. Code: `lib/group_spaces.dart`, `lib/app_mobile/group_flow.dart`, `lib/vault_facts.dart`, `lib/widgets/vault_page.dart`, `lib/app_mobile/vault_page_flow.dart`.

CLI: `anthorum group-sync-build <space-dir> <member-id> <out.anthorumsync>`, `anthorum group-sync-open <file.anthorumsync> <space-dir>`. Code: `packages/anthorum_core/lib/src/group_space.dart`.

### Boxes and devices

One screen says where every box is and who has it. The list of boxes (**Boxes and devices**) and Settings > Sync > My other devices both open it, and what needs you stays on top. A switch gives two views of the same facts:

- **Boxes**: a card per box with one line of state, the devices it is on and the people it is with, each with when it was last seen and what waits. Its last row adds a device or a person (for a box you only read, a device of yours) on the Add page.
- **Devices**: a card per device with whose it is, when it was last seen, its boxes and the ones of yours it does not have (**Give it a box**). This phone is first, and the Nextcloud backup counts as a device. **Add a device** is at the end.

"Last seen" is the time of the last sync on this device, so it is per device and not per box. A tap on a card's header opens the box's page or the device's page. A tap on a person, here or on the box's page, opens one sheet with their right, **Can edit**, **Can comment** or **Reads only**; the owner's own row says Owner. Only the owner of the box changes it, and for everyone else it is greyed. It works on a box that is not open, and it says when rights do not count yet because someone's app is too old. Code: `lib/widgets/settings/sync_overview_page.dart`, `lib/widgets/settings/box_cards.dart`, `lib/widgets/person_sheet.dart`, `lib/p2p/sync_overview.dart`, `lib/box_facts.dart`.

The **Add page** is the same for every box. It opens from a box card, from **Give it a box** on a device card (after picking the box) and from **Add a person** and **Add a device** on the box's page. It offers a device of yours (a known one with a tap, a new one with a code) and a person (someone from another box with a tap, someone new with a code or a file), and whether they can edit, comment or only read. A box becomes shared when the first person is added. Neither adding, nor changing a role, pausing or removing makes that box the open one. Code: `lib/widgets/add_to_box_page.dart`, `lib/app_mobile/add_to_box_flow.dart`.

### What people see first

A shared box or a share never opens on the empty Journal. It opens on the marked page, else on the page its maker's app named (`open`, shares only), else on the Library with the list of its pages (`lib/first_page.dart`). With two marks the first by path counts, on every device.

Choose the first page. Open the page people should see first, then its menu > **Open this box here**. A trip: the plan with the dates, where you stay and a link to each day. A course: "Start here", with what the course is, lesson 1 and how to hand in work. Without it people see the list of pages. A page that an installed extension brought has no such entry. In a page made by hand it is `properties: (first_page: true)` in the header.

## Typing together

Two paired devices that sync the same box and have the same note open show each other's typing at once (LV.1 to LV.3). It is off by default and turned on per device (below). No account and no server: it uses the link P2P sync already has, also on one router with the internet off.

- **Off by default (LV.3b)**: each device keeps its own choice in `.anthorum/live.json` (`{"on": true}`, with the device's own bookkeeping, never synced; `lib/live/live_setting.dart`). While it is off the device opens no live socket and closes one that a paired device opens, so nothing of this runs. The switch is on the Sync page, under Paired devices: **Typing together** (LV.3c; shown when the box has a paired device), and takes effect at once. Turn it on on both devices.
- **Who**: only the box's `peers`. A share's recipients get 403 on `/anthorum-live`, as on every box path.
- **When**: while a `.typ` note is open, the app is in front and P2P runs. Closing the note, or the app going to the background, sends `close` and drops the state. Nothing of it is written to the box.
- **Start**: both devices must start from the same text; what one of them typed since it opened the note is sent as an update. Each sends `open` with the note's path and the digest of its text; the device with the larger node id offers, the other answers. If the texts differ, both save and ask for an ordinary sync, and the offer is made again when the text changed or after 5 seconds, at most 5 times. After that the note stays with ordinary sync until it is opened again.
- **While live**: every edit goes out as an `update` and is merged letter by letter; no device orders the changes. Your caret, your keyboard and the word you are typing stay where they are. Undo goes back only to the last change that came from the other device.
- **Keys on their way (LV.10)**: the system's keyboard has its own copy of the text, so a key pressed just before the other person's letters arrive still comes with the older text. `lib/live/late_keys.dart` finds the text the key was pressed on and makes the same edit in the present one, so no letter of either side goes away.
- **Three devices**: they join when they start from the same text. A device that is paired with only one of the others gets the rest through that one.
- **Files and sync**: each device saves its own file as always. A sync between two devices that type together waits for a pause of 2 seconds, so both files are saved and equal; without a pause in 10 seconds the next pass tries again. A text another program writes into the file counts as an edit made on that device.
- **Limit**: a note over 100,000 characters stays with ordinary sync.

Code: `lib/live/live_text.dart` (merging), `lib/live/live_link.dart` (messages), `lib/live/live_session.dart` (one open note), hooks in `lib/workspace_controller.dart` and `lib/app_mobile/p2p_flow.dart`.

## Conflicts

Read-only shares cannot conflict: the owner's version wins and recipients' notes live in `mine/`. Group spaces keep both versions (above).
