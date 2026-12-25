import 'dart:convert';
import 'dart:typed_data';

import 'storage.dart';

/// Family AI over the share link (decision 0059, AIP.5-AIP.7): a recipient
/// of a live share whose owner switched on [shareReadsScreenshots] sends its
/// screenshots to the owner's device; they wait in the owner's vault under
/// [dropsDir] (synced, so the machine with the AI server sees them), are read
/// there by `tool/drop_worker.py` with the owner's own servers and keys, and
/// the finished notes wait under [dropsOutDir] until the recipient fetches
/// them into its shared space's `mine/screenshots/`. Nothing lands among the
/// owner's own notes.
const dropsDir = '_system/drops';
const dropsOutDir = '_system/drops-out';

/// Largest screenshot a recipient may send.
const dropMaxBytes = 20 * 1024 * 1024;

/// How many screenshots of one recipient may wait to be read. They land in the
/// owner's synced vault, so one phone must not be able to fill it.
const dropMaxWaiting = 100;

/// A recipient already has [dropMaxWaiting] screenshots waiting.
class DropsFull implements Exception {
  const DropsFull();
}

const dropImageExtensions = {'.png', '.jpg', '.jpeg', '.webp', '.heic'};

/// Where a recipient's fetched notes go inside its shared space: `mine/`
/// survives share updates.
const dropResultsDir = 'mine/screenshots';

/// The share record key (kept in [ShareRecord.extra]) listing what the
/// owner's AI does for this share's recipients.
const shareAiHelpKey = 'ai_help';

bool shareReadsScreenshots(Map<String, Object?> extra) =>
    extra[shareAiHelpKey] is List &&
    (extra[shareAiHelpKey] as List).contains('screenshots');

final _idPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$');
final _namePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._ -]{0,119}$');

/// A safe file name for a dropped screenshot, or null when [name] is not one
/// (path parts, hidden files, other types).
String? dropImageName(String name) {
  if (!_namePattern.hasMatch(name) || name.contains('..')) return null;
  final dot = name.lastIndexOf('.');
  if (dot < 1) return null;
  return dropImageExtensions.contains(name.substring(dot).toLowerCase())
      ? name
      : null;
}

String? _folder(String root, String share, String recipient) =>
    _idPattern.hasMatch(share) && _idPattern.hasMatch(recipient)
    ? '$root/$share/$recipient'
    : null;

/// Stores a screenshot [recipient] sent for share [share]. Returns its vault
/// path, or null when the name, ids or size are refused. A file already there
/// with the same name is kept (a resend is a no-op). Throws [DropsFull] when
/// too many are waiting.
Future<String?> saveDrop(
  VaultStorage storage, {
  required String share,
  required String recipient,
  required String name,
  required Uint8List bytes,
}) async {
  final folder = _folder(dropsDir, share, recipient);
  final file = dropImageName(name);
  if (folder == null ||
      file == null ||
      bytes.isEmpty ||
      bytes.length > dropMaxBytes) {
    return null;
  }
  final path = '$folder/$file';
  if (await storage.exists(path)) return path;
  if (await pendingDrops(storage, share: share, recipient: recipient) >=
      dropMaxWaiting) {
    throw const DropsFull();
  }
  await storage.createDirectory(folder);
  await storage.writeBytes(path, bytes);
  return path;
}

/// The finished notes for [recipient] of [share]: note file name -> text.
Future<Map<String, String>> readDropResults(
  VaultStorage storage, {
  required String share,
  required String recipient,
}) async {
  final folder = _folder(dropsOutDir, share, recipient);
  if (folder == null || !await storage.exists(folder)) return const {};
  final results = <String, String>{};
  for (final entry in await storage.list(path: folder)) {
    final name = entry.path.split('/').last;
    if (entry.isDirectory || !name.endsWith('.typ')) continue;
    results[name] = await storage.readText(entry.path);
  }
  return results;
}

/// Screenshots of [recipient] still waiting to be read (no note yet).
Future<int> pendingDrops(
  VaultStorage storage, {
  required String share,
  required String recipient,
}) async {
  final folder = _folder(dropsDir, share, recipient);
  if (folder == null || !await storage.exists(folder)) return 0;
  final done = (await readDropResults(
    storage,
    share: share,
    recipient: recipient,
  )).keys.map(_stem).toSet();
  var waiting = 0;
  for (final entry in await storage.list(path: folder)) {
    final name = entry.path.split('/').last;
    if (!entry.isDirectory &&
        dropImageName(name) != null &&
        !done.contains(_stem(name))) {
      waiting++;
    }
  }
  return waiting;
}

String _stem(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? name : name.substring(0, dot);
}

/// Writes fetched [results] into a shared space's [dropResultsDir]; a note
/// already there (maybe edited) is kept. Returns the paths written.
Future<List<String>> importDropResults(
  VaultStorage space,
  Map<String, String> results,
) async {
  final written = <String>[];
  for (final entry in results.entries) {
    final name = entry.key;
    if (!_namePattern.hasMatch(name) || !name.endsWith('.typ')) continue;
    final path = '$dropResultsDir/$name';
    if (await space.exists(path)) continue;
    await space.createDirectory(dropResultsDir);
    await space.writeText(path, entry.value);
    written.add(path);
  }
  return written;
}

/// JSON body of a results answer, and its parse; the parse drops anything
/// that is not a name -> text pair.
String encodeDropResults(Map<String, String> results) => jsonEncode(results);

Map<String, String> decodeDropResults(String body) {
  final data = jsonDecode(body);
  if (data is! Map) return const {};
  return {
    for (final e in data.entries)
      if (e.key is String && e.value is String)
        e.key as String: e.value as String,
  };
}
