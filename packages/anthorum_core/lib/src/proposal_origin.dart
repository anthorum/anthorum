/// Where a suggestion came from, and whether the app may accept it without
/// asking (SL.11). Every kind of proposal and every decision on one carries
/// one of these words, so the weekly numbers can be split by it.
library;

import 'dart:convert';

import 'attention.dart';
import 'group_space.dart' show groupSpacePath;
import 'mounts.dart';
import 'share.dart' show shareOwnNotesDir, shareSpaceRecordPath;
import 'storage.dart';

const deviceOrigin = 'device';
const pairedOrigin = 'paired';
const shareOrigin = 'share';
const packOrigin = 'pack';
const feedOrigin = 'feed';
const agentOrigin = 'agent';

/// In the numbers: a row from before origins were recorded.
const unknownOrigin = 'unknown';

/// Only what the owner's own devices found may be accepted without asking.
/// Anything else, also an origin this version does not know, waits for a yes.
bool mayAcceptAutomatically(String origin) =>
    origin == deviceOrigin || origin == pairedOrigin;

/// The origin of a suggestion about the note at [path].
///
/// Other people write in a shared or a group space, in mounted folders and in
/// review notes, so a suggestion made from that text is theirs, whichever
/// device read it. For the owner's own text, [madeOn] is the host that made
/// the suggestion and [host] this one; without them it counts as this device.
Future<String> proposalOrigin(
  VaultStorage storage,
  String path, {
  String? madeOn,
  String? host,
}) async {
  if (path.startsWith(mountPrefix)) return _mountOrigin(storage, path);
  if (path.startsWith('notes/reviews/from-')) return shareOrigin;
  if (await storage.exists(groupSpacePath)) return shareOrigin;
  if (await storage.exists(shareSpaceRecordPath) &&
      !path.startsWith('$shareOwnNotesDir/')) {
    return shareOrigin;
  }
  return madeOn == null || host == null || madeOn == host
      ? deviceOrigin
      : pairedOrigin;
}

Future<String> _mountOrigin(VaultStorage storage, String path) async {
  try {
    final id = path.split('/')[1];
    for (final mount in parseMounts(
      utf8.decode(await storage.readBytes(mountsSettingsPath)),
    )) {
      if (mount.id == id && mount.source.extra['botVault'] == true) {
        return feedOrigin;
      }
    }
  } catch (_) {
    // No readable list: still not the owner's own text.
  }
  return packOrigin;
}

/// The origin of [row], also for rows from before it was recorded when their
/// source says it.
String decisionOrigin(Decision row) =>
    row.origin ??
    switch (row.source) {
      'agent-edit' => agentOrigin,
      'openlabtwin' || 'lab' || 'github' => feedOrigin,
      _ => unknownOrigin,
    };

/// [row] with its origin filled in: what its source says, else where the note
/// it is about ([Decision.target], or the item) belongs.
Future<Decision> withDecisionOrigin(VaultStorage storage, Decision row) async {
  if (row.origin != null) return row;
  final known = decisionOrigin(row);
  final target = row.target;
  return Decision(
    at: row.at,
    device: row.device,
    item: row.item,
    source: row.source,
    action: row.action,
    target: target,
    context: row.context,
    origin: known != unknownOrigin
        ? known
        : await proposalOrigin(
            storage,
            target != null && target.endsWith('.typ') ? target : row.item,
          ),
  );
}
