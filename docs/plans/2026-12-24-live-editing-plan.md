# Typing together in one note: plan (LV, 2026-12-24)

Owner, 2026-12-24: is real-time work on one document possible, and how? Plan it and build it today. Research and the choice of tools: `docs/research/2026-12-24-live-editing.md`. Tasks: tracker section LV.

## What the user gets

Two devices that sync the same vault have the same note open. What one types shows on the other within a second. Two people typing in the same line both keep their words. Nothing to turn on, no account, no server; it works on one router with the internet off, over the link sync already uses.

## Rules that do not change

- The note stays a plain `.typ` file and the file is the truth. Live state lives in memory while the note is open, and is never written to the vault. The note format does not change.
- Each device saves its own file as always. Ordinary sync still runs; the same text on both sides is not a conflict.
- A session carries one note, and only between devices that already sync that vault (`peers`). A share's recipients (`shareRecipients`) are refused. Nothing reaches a vault the other device does not already have.
- No host: no device orders the changes. A device that leaves takes nothing with it.
- No traffic when no note is open, or when the app is in the background.

## Parts

```
editor  <->  LiveSession (LV.3)  <->  LiveText (LV.1)      merge
                   |
               LiveLink (LV.2)  <- WebSocket /anthorum-live on the peer's sync server ->  other device
```

### LV.1 Live text: `lib/live/live_text.dart`

The only file that imports the merge library. Library: `yjs_dart` from pub.dev (a Dart translation of Yjs; read its README for the import name). If it cannot pass the tests below, use `crdt_lf` (`CRDTFugueTextHandler`) behind the same class and say so in the answer.

```dart
/// One note's text while it is open on several devices.
class LiveText {
  /// Starts from [text]. Two devices that start from the same text hold the
  /// same state, so their later edits merge without doubling the text.
  LiveText(String text);

  String get text;

  /// The user changed the text to [newText]. Returns the bytes to send to the
  /// other devices, or null when nothing changed.
  Uint8List? replace(String newText);

  /// Applies bytes another device sent (any order, repeats allowed). Returns
  /// null when the text did not change.
  LiveTextChange? apply(Uint8List update);

  /// Everything this copy holds, for a device that missed updates.
  Uint8List state();
}

class LiveTextChange {
  final String text;
  /// Where a caret that stood at [offset] in the old text stands now.
  int moved(int offset);
}
```

- `replace` finds the changed span (common start and end) and sends only that as one delete and one insert. Offsets are UTF-16 code units, as in a Dart `String` and Flutter's `TextSelection`.
- The same start state on two devices: build the first content with a fixed client id (0), then switch to a random one. Two copies built apart from the same text must merge to that text once, not twice.
- Tests (`test/live/live_text_test.dart`, plain `test`, no widgets):
  1. An update from A applied on B gives A's text.
  2. Three copies, 300 seeded rounds: each round a random copy inserts or deletes at a random place (letters, an emoji, a line break), updates are delivered late, in a shuffled order and some twice; after all are delivered the three texts are equal.
  3. Two copies made apart from the same text, each edited, then exchanged: equal, and the start text is there once.
  4. Both type in the same line at the same place: both words are in the result.
  5. `moved` keeps a caret after an insert before it, and leaves one before it alone.
- Check: `tool/quiet.sh flutter test test/live/live_text_test.dart` and `tool/quiet.sh flutter analyze lib/live test/live`.
- Touch only: `pubspec.yaml`, `pubspec.lock`, `lib/live/live_text.dart`, `test/live/live_text_test.dart`.

### LV.2 Live link: `lib/live/live_link.dart`, one route in `lib/p2p/vault_dav_server.dart`, wiring in `lib/p2p/p2p_service.dart`

Carries small messages between the devices that sync one vault. It knows nothing about text.

```dart
class LiveMessage {
  final String kind;      // 'open' | 'close' | 'update' | 'state' | 'caret'
  final String note;      // vault path of the note
  final String? digest;   // 'open': sha256 of the text the sender starts from
  final Uint8List? bytes; // 'update', 'state'
  final Map<String, Object?>? data; // 'caret': {offset, name}
  // toBytes / fromBytes: one binary WebSocket frame per message
}

class LiveLink {
  /// Messages from other devices, with the sender's node id.
  Stream<(String from, LiveMessage message)> get messages;
  /// Devices connected right now.
  Set<String> get connected;
  Stream<Set<String>> get connectedChanges;
  void send(LiveMessage message, {String? to}); // to: one device, default all
  /// A socket the server accepted from [peerId], or one this device opened.
  void attach(String peerId, WebSocket socket);
  Future<void> close();
}
```

- Server: `VaultDavServer` gets `static const livePath = '/anthorum-live'` and a callback `void Function(String from, WebSocket socket)? onLive`. A `GET` on that path with a WebSocket upgrade is handled after the same credential check as every request. It is placed after the `shares != null` refusal, so a share recipient gets 403 like on every vault path. With no `onLive`, 404. The response of an upgraded request must not be closed by `handle`'s `finally`.
- Client: `P2pService` owns one `LiveLink` for its vault. `Future<void> liveConnect()` opens, for each paired device that is not connected and not paused, `ws://127.0.0.1:<node.openPort(peer)>/anthorum-live` with the same Basic credentials as `_notify`, and attaches it. Both sides may dial; when two sockets to one device exist, keep the one opened by the device with the smaller node id and close the other. `liveDisconnect()` closes all. Nothing dials by itself: LV.3 calls `liveConnect` while a note is open and the app is in front.
- A message over 2 MB, or one that does not parse, closes that socket. A socket that closes leaves `connected`.
- Tests (`test/live/live_link_test.dart`, no iroh): two `VaultDavServer`s on loopback with `authorize`, a `WebSocket.connect` between them; a message passes both ways; wrong password gets 401; a user for whom `shareAccess` answers a set gets 403; two sockets to one device end as one.
- Check: `tool/quiet.sh flutter test test/live/live_link_test.dart test/p2p` (or the existing test files of `vault_dav_server.dart` and `p2p_service.dart`, find them with `tool/explore.sh lib/p2p/vault_dav_server.dart`) and `tool/quiet.sh flutter analyze lib/live lib/p2p test/live`.
- Touch only: `lib/live/live_link.dart`, `lib/p2p/vault_dav_server.dart`, `lib/p2p/p2p_service.dart`, `test/live/live_link_test.dart`. Do not rename the existing `/tylog-*` paths: another task renames them.

### LV.3 Session and editor: `lib/live/live_session.dart`, hooks in `lib/workspace_controller.dart` and `lib/app_mobile.dart` (after LV.1 and LV.2)

One `LiveSession` for the note open in the editor.

- Start: when a `.typ` note of a vault with running P2P opens (and again when the app returns to the front), call `liveConnect()` and send `open` with the note's path and the digest of the editor's text. Stop: on closing the note, on the app going to the background, on P2P stopping: send `close`, drop the state.
- Joining: when another device's `open` for the same path arrives (or its answer to ours) and the digests are equal, both build `LiveText` from their text and are live. When the digests differ: save, ask for an ordinary sync now (`syncAll`), and send `open` again when the text changed or after 5 seconds; at most 5 tries, then stay as today (not live) until the note is opened again.
- While live: every local edit (`WorkspaceController.edit`) goes through `LiveText.replace` and is sent as `update`. An incoming `update` goes through `LiveText.apply`; the new text is put into the workspace as an edit (so it is saved as always) and the editor shows it with the caret moved by `moved`, without losing an open keyboard or the line being typed. Local edits made while a remote change is being applied must not be lost: apply remote changes against `LiveText`, never by replacing the text with a copy that is a moment old.
- A device that joins a note two others already edit gets `state` from one of them after equal digests cannot be had: out of scope today; with three devices each pair starts from the same digest or stays not live.
- A text that an outside change replaced on disk while live (sync wrote the file): treat it as a local edit (`replace`).
- Tests: `test/live/live_session_test.dart` with two `WorkspaceController`s on temp vaults and two `LiveLink`s joined in memory: typing on one shows on the other; typing on both in the same line keeps both; the caret on the receiving side stays on its character; different digests do not start a session; after the session both files hold the same text and a sync pass between the two vaults reports no conflict.
- Check: `tool/quiet.sh flutter test test/live` and `tool/quiet.sh flutter analyze`.
- No new screen, sheet or dialog in this task.

### LV.4 Who is here (after LV.3)

A small mark in the editor's header when another device has the note open, and the other caret in the text (`caret` messages, never saved). Through the design system: frame light and dark, `design/screens.json`, test, `design/screen_inventory.json`.

### LV.5 Device check (needs the owner)

Mac and phone on one router, the internet off: type on both in one note for a minute; both end the same; the Devices page shows no conflict.

### LV.6 Group spaces over the link

A group space is a small vault several people edit; today its changes travel as `.tylogsync` files. A member pairs their device with another member's for that vault only, changes then travel by themselves, and LV.3 works there as between own devices. Needs: pairing limited to one vault checked against the 17 Dec case (a device paired to two vaults must not pass notes between them), and the group's keep-both rule joined with sync's conflict rule.

## Docs when LV.3 is in

`docs/sharing.md` gets a section "Typing together", `CHANGELOG.md` a line, `USER_MANUAL.md` two sentences under sync.
