import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;

import '../nextcloud_sync.dart';
import '../settled_pages.dart';
import '../sync_versions.dart' show keepSyncVersion;
import 'package:anthorum_ui/vault_storage.dart';
import 'conflict_merge.dart';

/// The remote bytes a dialog may show, given what the record says exists.
///
/// A record marked `remoteExists: false` still carries `remoteSnapshot` — the
/// last known content of a file that was deleted on the server. Showing those
/// bytes as "the Nextcloud version" is a lie with teeth: the dialog would
/// offer to keep a text that is no longer there, while the resolve takes the
/// `remoteExists == false` branch and *deletes the local file*. The two halves
/// are each correct alone and destructive together.
///
/// So the record is authoritative about existence, and the snapshot is only
/// shown for a side that still exists.
List<int>? conflictRemoteBytesToShow(
  SyncConflict conflict,
  List<int>? snapshotBytes,
) => conflict.remoteExists ? snapshotBytes : null;

/// The bytes of one side as text, or null when there are none or they are not
/// valid UTF-8. Decoding a broken file anyway would replace what can't be read,
/// and a merge would then write the damaged text to both sides.
String? conflictText(List<int>? bytes) {
  if (bytes == null) return null;
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}

/// What a person calls the file at [path]: its name without folder and `.typ`.
String conflictPageName(String path) {
  final name = path.split('/').last;
  return name.endsWith('.typ') ? name.substring(0, name.length - 4) : name;
}

/// How to save [text]. A text that is exactly one side keeps that side's own
/// bytes; anything else is written to both.
SyncConflictResolution resolutionForText(
  String text, {
  required String local,
  required String remote,
}) => text == local
    ? SyncConflictResolution.keepLocal
    : text == remote
    ? SyncConflictResolution.keepRemote
    : SyncConflictResolution.merge;

/// Whether saving [text] would break a JSON file that is fine on both sides:
/// lines of two JSON files put together are rarely JSON.
bool mergeBreaksJson(
  String path,
  String text, {
  required String local,
  required String remote,
}) {
  if (!path.endsWith('.json')) return false;
  bool parses(String source) {
    try {
      jsonDecode(source);
      return true;
    } on FormatException {
      return false;
    }
  }

  return !parses(text) && parses(local) && parses(remote);
}

/// What the conflict dialog calls the other side: Nextcloud (or "the
/// server" when [webDav]: a plain WebDAV server), or the paired
/// device the record names. An untagged record on a vault without Nextcloud
/// came from its one paired device. [peers] maps node ids to device names.
String conflictRemoteName({
  required String? peerId,
  required bool cloudReady,
  required Map<String, String> peers,
  bool webDav = false,
}) {
  final id =
      peerId ?? (!cloudReady && peers.length == 1 ? peers.keys.single : null);
  if (id == null) {
    if (!cloudReady && peers.isNotEmpty) return 'the other device';
    return webDav ? 'the server' : 'Nextcloud';
  }
  return peers[id] ?? 'the other device';
}

/// One place where two copies differ: a block of each side that stand for each
/// other ([local] and [remote] both set), or lines only one side has.
class ConflictPlace {
  const ConflictPlace({
    this.local,
    this.remote,
    this.localText = '',
    this.remoteText = '',
  });

  /// Index of each side's block in the list the places were made from.
  final int? local;
  final int? remote;
  final String localText;
  final String remoteText;
}

/// The places where [blocks] differ, in the page's order. A run with exactly
/// one block of each side is one place, where one text stands for the other;
/// any other run gives a place per block.
List<ConflictPlace> conflictPlaces(List<ConflictBlock> blocks) {
  final out = <ConflictPlace>[];
  var at = 0;
  while (at < blocks.length) {
    if (blocks[at].side == ConflictSide.both) {
      at++;
      continue;
    }
    var end = at;
    while (end < blocks.length && blocks[end].side != ConflictSide.both) {
      end++;
    }
    final run = [for (var i = at; i < end; i++) i];
    final sides = {for (final i in run) blocks[i].side};
    if (run.length == 2 && sides.length == 2) {
      final local = run.firstWhere((i) => blocks[i].side == ConflictSide.local);
      final remote = run.firstWhere((i) => i != local);
      out.add(
        ConflictPlace(
          local: local,
          remote: remote,
          localText: blocks[local].text,
          remoteText: blocks[remote].text,
        ),
      );
    } else {
      for (final i in run) {
        final here = blocks[i].side == ConflictSide.local;
        out.add(
          ConflictPlace(
            local: here ? i : null,
            remote: here ? null : i,
            localText: here ? blocks[i].text : '',
            remoteText: here ? '' : blocks[i].text,
          ),
        );
      }
    }
    at = end;
  }
  return out;
}

/// A line of page code as a person reads it: without quotes, escapes and the
/// brackets of a call, and with single spaces.
String readableLine(String text) => text
    .replaceAll(RegExp(r'[\\"#]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'[(),]+\s*$'), '')
    .trim();

/// What changed from [old] to [fresh] in words: the changed part of each, and
/// a little of the same text around it. Texts with little in common come back
/// whole.
({String before, String old, String fresh, String after}) readableChange(
  String old,
  String fresh,
) {
  bool inWord(String text, int at) =>
      at > 0 &&
      at < text.length &&
      RegExp(r'\w').hasMatch(text[at - 1]) &&
      RegExp(r'\w').hasMatch(text[at]);
  final most = old.length < fresh.length ? old.length : fresh.length;
  var start = 0;
  while (start < most && old[start] == fresh[start]) {
    start++;
  }
  while (inWord(old, start) || inWord(fresh, start)) {
    start--;
  }
  var tail = 0;
  while (tail < most - start &&
      old[old.length - 1 - tail] == fresh[fresh.length - 1 - tail]) {
    tail++;
  }
  while (inWord(old, old.length - tail) || inWord(fresh, fresh.length - tail)) {
    tail--;
  }
  final same = start + tail;
  // Where they differ only in the signs left out below, those are shown.
  String clean(String text, String other, String Function(String) how) =>
      how(text) == how(other) ? text : how(text);
  if (old.contains('\n') || fresh.contains('\n') || same * 2 < most) {
    return (
      before: '',
      old: clean(old, fresh, readableLine),
      fresh: clean(fresh, old, readableLine),
      after: '',
    );
  }
  var before = readableLine(old.substring(0, start));
  if (before.length > 32) {
    final cut = before.indexOf(' ', before.length - 32);
    before = '…${before.substring(cut < 0 ? before.length - 32 : cut + 1)}';
  }
  var after = readableLine(old.substring(old.length - tail));
  if (after.length > 24) after = '${after.substring(0, 24)}…';
  final was = old.substring(start, old.length - tail);
  final now = fresh.substring(start, fresh.length - tail);
  String bare(String text) => text.replaceAll(RegExp(r'[\\"#]'), '');
  return (
    before: before.isEmpty ? '' : '$before ',
    old: clean(was, now, bare),
    fresh: clean(now, was, bare),
    after: after.isEmpty ? '' : ' $after',
  );
}

/// How putting the other copy back went, as the person reads it.
enum PutBack {
  done('The other copy is back'),
  changed(
    'The page changed since, so it was left as it is. '
    'The other copy is in Older versions.',
  ),
  notSaved(
    'Could not save the page, so it was left as it is. '
    'The other copy is in Older versions.',
  );

  const PutBack(this.said);

  final String said;
}

/// Takes back the answer to a conflict that kept one whole side: the page gets
/// the [other] text again, as an edit of this device, and the [kept] one stays
/// as a copy. [PutBack.changed], and the page is left alone, when it is no
/// longer [kept]: someone wrote in it since. [mutate] is the page's own save path, which knows
/// about an open editor.
Future<PutBack> putOtherCopyBack({
  required VaultStorage storage,
  required String path,
  required String kept,
  required String other,
  required Future<bool> Function(
    String path,
    String Function(String current) transform,
  )
  mutate,
}) async {
  var changed = false;
  await keepSyncVersion(storage, path, utf8.encode(kept));
  final saved = await mutate(path, (current) {
    changed = current != kept;
    return changed ? current : other;
  });
  return changed
      ? PutBack.changed
      : saved
      ? PutBack.done
      : PutBack.notSaved;
}

/// Puts the copy back that sync did not take in [page], and notes it. The page
/// is left alone when it changed since.
Future<PutBack> undoSettledPage(
  VaultStorage storage,
  SettledPage page, {
  required Future<bool> Function(
    String path,
    String Function(String current) transform,
  )
  mutate,
}) async {
  final now = await storage.readBytes(page.path);
  if (sha256.convert(now).toString() != page.keptSha256) {
    return PutBack.changed;
  }
  final kept = conflictText(now);
  final other = conflictText(await storage.readBytes(page.copyPath));
  if (kept == null || other == null) return PutBack.notSaved;
  final back = await putOtherCopyBack(
    storage: storage,
    path: page.path,
    kept: kept,
    other: other,
    mutate: mutate,
  );
  if (back == PutBack.done) await markSettledUndone(storage, page);
  return back;
}
