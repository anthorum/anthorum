import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'storage.dart';
import 'values.dart';
import 'write_turns.dart';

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

/// Largest picture or recording a recipient may send.
const dropMaxBytes = 20 * 1024 * 1024;

/// How many screenshots of one recipient may wait to be read. They land in the
/// owner's synced vault, so one phone must not be able to fill it.
const dropMaxWaiting = 100;

/// A recipient already has [dropMaxWaiting] screenshots waiting.
class DropsFull implements Exception {
  const DropsFull();
}

const dropImageExtensions = {'.png', '.jpg', '.jpeg', '.webp', '.heic'};
const dropAudioExtensions = {
  '.m4a',
  '.aac',
  '.mp3',
  '.wav',
  '.ogg',
  '.opus',
  '.flac',
};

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

/// A safe file name for a dropped picture or recording, or null when [name]
/// is not one (path parts, hidden files, other types).
String? dropFileName(String name) {
  if (!_namePattern.hasMatch(name) || name.contains('..')) return null;
  final dot = name.lastIndexOf('.');
  if (dot < 1) return null;
  final extension = name.substring(dot).toLowerCase();
  return dropImageExtensions.contains(extension) ||
          dropAudioExtensions.contains(extension)
      ? name
      : null;
}

/// The name a picked file is sent under: phones name files in any alphabet
/// and give many the same name, so letters the owner's device refuses become
/// dashes and the content adds six characters. Sending it again gives the
/// same name.
String dropSendName(String name, Uint8List bytes) {
  final dot = name.lastIndexOf('.');
  final stem = (dot < 0 ? name : name.substring(0, dot))
      .replaceAll(RegExp('[^A-Za-z0-9_ ]+'), '-')
      .replaceAll(RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9]+$'), '');
  final short = stem.length > 80 ? stem.substring(0, 80) : stem;
  final mark = sha1.convert(bytes).toString().substring(0, 6);
  return '${short.isEmpty ? 'file' : short}-$mark'
      '${dot < 0 ? '' : name.substring(dot)}';
}

/// Keeps a sent file in the shared space, for its note to show.
Future<void> keepSentDrop(
  VaultStorage space,
  String name,
  Uint8List bytes,
) async {
  final path = '$dropResultsDir/$name';
  if (dropFileName(name) == null) return;
  // Sent again: its note may come back even when it was deleted here.
  final seen = await _seenResults(space);
  if (seen.remove('${_stem(name)}.typ') != null) {
    await space.writeText(_seenPath, jsonEncode(seen));
  }
  if (await space.exists(path)) return;
  await space.createDirectory(dropResultsDir);
  await space.writeBytes(path, bytes);
}

String? _folder(String root, String share, String recipient) =>
    _idPattern.hasMatch(share) && _idPattern.hasMatch(recipient)
    ? '$root/$share/$recipient'
    : null;

/// Stores a picture or recording [recipient] sent for share [share]. Returns its vault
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
  final file = dropFileName(name);
  if (folder == null ||
      file == null ||
      bytes.isEmpty ||
      bytes.length > dropMaxBytes) {
    return null;
  }
  // One at a time for each sender, or files sent at once pass the limit
  // together.
  final before = _saving[folder];
  final turn = Completer<void>();
  _saving[folder] = turn.future;
  try {
    await before;
    final path = '$folder/$file';
    if (await storage.exists(path)) return path;
    if (await pendingDrops(storage, share: share, recipient: recipient) >=
        dropMaxWaiting) {
      throw const DropsFull();
    }
    await storage.createDirectory(folder);
    await storage.writeBytes(path, bytes);
    return path;
  } finally {
    turn.complete();
    if (identical(_saving[folder], turn.future)) _saving.remove(folder);
  }
}

final _saving = <String, Future<void>>{};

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

/// Files of [recipient] still waiting to be read (no note yet).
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
        dropFileName(name) != null &&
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

/// The notes that came back before, with a checksum: one the person deleted
/// stays deleted.
const _seenPath = 'mine/notes-received.json';

Future<Map<String, Object?>> _seenResults(VaultStorage space) async {
  if (!await space.exists(_seenPath)) return {};
  try {
    final data = jsonDecode(await space.readText(_seenPath));
    return data is Map<String, Object?> ? data : {};
  } on FormatException catch (_) {
    return {}; // damaged: at worst a deleted note comes back once
  }
}

/// A "Not read: …" note as Local AI wrote it, with nothing added to it.
final _notRead = RegExp(
  r'\)\n\nThis file could not be read: [^\n]*\n(?:\n#\w+\.attachment\([^\n]*\n)?\s*$',
);

/// Writes fetched [results] into a shared space's [dropResultsDir]; a note
/// already there (maybe edited) is kept, unless it only says that the file
/// could not be read. One that was deleted stays deleted. A note shows the file it was made
/// from when that is still in the space ([keepSentDrop]). Returns the paths
/// written.
Future<List<String>> importDropResults(
  VaultStorage space,
  Map<String, String> results,
) async {
  final written = <String>[];
  final seen = await _seenResults(space);
  final before = jsonEncode(seen);
  for (final entry in results.entries) {
    final name = entry.key;
    if (!_namePattern.hasMatch(name) || !name.endsWith('.typ')) continue;
    final path = '$dropResultsDir/$name';
    final mark = sha1.convert(utf8.encode(entry.value)).toString();
    final known = seen[name] == mark;
    seen[name] = mark;
    if (known) continue;
    final file = await _sentFile(space, _stem(name), entry.value);
    await space.createDirectory(dropResultsDir);
    await inWriteTurn(space, path, () async {
      if (await space.exists(path) &&
          (_notRead.hasMatch(entry.value) ||
              !_notRead.hasMatch(await space.readText(path)))) {
        return;
      }
      await space.writeText(path, '${entry.value}$file');
      written.add(path);
    });
  }
  final after = jsonEncode(seen);
  if (after != before) {
    await space.createDirectory('mine');
    await space.writeText(_seenPath, after);
  }
  return written;
}

final _helperImport = RegExp(
  r'^#import "/_system/(?:tylog|anthorum)\.typ" as (\w+)',
  multiLine: true,
);

/// The lines that show the file a note was made from, or nothing.
Future<String> _sentFile(VaultStorage space, String stem, String note) async {
  final helper = _helperImport.firstMatch(note)?[1];
  if (helper == null || !await space.exists(dropResultsDir)) return '';
  // Names as listed: a Mac's disk answers yes to any case of a name.
  final kept = {
    for (final entry in await space.list(path: dropResultsDir))
      entry.path.split('/').last,
  };
  for (final extension in [...dropImageExtensions, ...dropAudioExtensions]) {
    for (final spelled in {extension, extension.toUpperCase()}) {
      if (!kept.contains('$stem$spelled')) continue;
      final file = typstString('/$dropResultsDir/$stem$spelled');
      return dropAudioExtensions.contains(extension)
          ? '\n#$helper.attachment($file, kind: "audio")[Recording]\n'
          // Typst cannot draw HEIC.
          : extension == '.heic'
          ? '\n#$helper.attachment($file)[Picture]\n'
          : '\n#$helper.attachment($file, kind: "image")'
                '[#image($file, width: 100%)]\n';
    }
  }
  return '';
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
