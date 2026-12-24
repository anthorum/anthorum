# Typing together in one note: what exists and what we build (2026-12-24)

Owner, 2026-12-24: is real-time work on one document possible, and how? Read from each project's public page on 2026-12-24; none was installed. No code was copied.

| Tool | Notes stay plain files | Merges by | Needs a server | Works on one router, no internet | Cost |
|---|---|---|---|---|---|
| [Relay](https://github.com/No-Instructions/Relay) (Obsidian plugin) | yes, Markdown on disk, edits by other programs are merged in | Yjs | yes, Relay's servers pass every update | no | paid above a free tier |
| [Peerdraft](https://community.obsidian.md/plugins/peerdraft) (Obsidian plugin) | yes | Yjs | short sessions over WebRTC, kept shares on its servers | not said | free 10 shares, then paid |
| [Logseq DB](https://logseq.io/page/e87c7359-51f7-44fe-87b3-4a0cd9f2dee3/695feeec-88be-4c5b-8bf2-572513c2f730) RTC | no, the database is the truth, Markdown is export only | its own server sync | yes, part of Logseq Pro | no | subscription |
| [Anytype](https://community.anytype.io/t/enabling-local-first-collaboration-beyond-the-lan/31044) | no, own object store | any-sync | own devices sync peer to peer; work with other people goes through a sync node | own devices only | free tier |
| [Zed](https://zed.dev/blog/crdts) | yes, the host's files | its own CRDT | yes, Zed's server | no | free |
| [CodeMirror collab](https://marijnhaverbeke.nl/blog/collaborative-editing-cm.html) | up to the app | one central order of changes | yes, one authority | only with a host | library |

Libraries for the merge, in Dart (pub.dev, 2026-12-24):

| Package | What | State |
|---|---|---|
| [yjs_dart](https://pub.dev/packages/yjs_dart) | Yjs translated to Dart line by line, same bytes as Yjs, with the sync and awareness (cursors) protocols, no dependencies, BSD-3 | 1.1.15, Feb 2026, one author |
| [crdt_lf](https://pub.dev/packages/crdt_lf) | Dart's own CRDT, text with the Fugue algorithm, snapshots | 5.5.0, Nov 2026, active, one author |
| [loro_dart](https://pub.dev/packages/loro_dart) | Loro (Rust) through FFI | discontinued |

**Used: `crdt_lf`.** `yjs_dart` was tried first and failed the tests of LV.1 the same day: an insert in the middle of the text doubled the text, and a delete stopped with "Length exceeded".

## Taken as ideas

- **The file stays the truth** (Relay): the merge state lives only while a note is open on two devices. Nothing new is written into the vault, the note format does not change.
- **Yjs as the wire format** (Relay, Peerdraft): the common format, so a browser or another editor can join later. Dropped with `yjs_dart`: updates travel in the format of `crdt_lf`.
- **Short sessions between the people present** (Peerdraft's fleeting sessions): no account, nothing kept on a server.
- **Cursors travel apart from the text** (Yjs awareness): they are never saved.

## Left out

- A server that passes or orders the changes (Relay, Logseq, Zed, CodeMirror): the app must work on one router with no internet.
- A database as the truth (Logseq DB, Anytype): notes stay `.typ` files.
- A Rust CRDT (Loro, yrs, Automerge): a new native build on every platform for something Dart can do.

## Gaps this closes

- Today two devices on one note see each other's text only after a save and a sync round (seconds to minutes), and two edits in one line become a conflict to resolve by hand.
- No tool above gives typing together with plain files and no server. Our devices already hold an encrypted link (iroh, with mDNS on the local network), so this needs no new service.

## Shape

- `LiveText` (`lib/live/live_text.dart`) wraps the merge library; nothing else imports it, so it can be swapped. A test with three copies typing at random proves they end the same.
- Both devices build the same start state from the same file text (same digest, fixed seed id), so no device is the host. Texts that differ go through the ordinary sync first.
- The link is a WebSocket at `/anthorum-live` on the server each paired device already runs for sync, with the same per-device secret. Share recipients get 403 there. One note per session: only notes both sides already hold.
- Each device saves its own file as always. The same text on both sides is not a conflict.

Plan and tasks: tracker section LV.
