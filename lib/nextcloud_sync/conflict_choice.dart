import 'dart:convert';

import '../nextcloud_sync.dart';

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
