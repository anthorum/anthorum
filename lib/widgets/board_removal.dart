import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../sync_versions.dart' show keepSyncVersion;
import '../write_turns.dart';

/// Whether [board] is the copy a save conflict left beside a board that
/// changed on another device (`<id>.conflict-<device>`).
bool isBoardCopy(Board board) => board.id.contains('.conflict-');

/// The name of [board] in a list: a copy says that it is one.
String boardRowTitle(Board board) =>
    isBoardCopy(board) ? '${board.title} (conflict copy)' : board.title;

/// What only the files of [boards] hold, in words ("2 text cards and 14 pen
/// strokes"); empty when the notes and tasks have it all.
String boardOwnContent(Iterable<Board> boards) {
  int cards(Set<String> types) =>
      boards.expand((b) => b.cards).where((c) => types.contains(c.type)).length;
  final parts = [
    for (final (n, one, many) in [
      (cards(const {'text'}), 'text card', 'text cards'),
      (cards(const {'asset'}), 'picture', 'pictures'),
      (cards(const {'url'}), 'web link', 'web links'),
      (boards.expand((b) => b.frames).length, 'frame', 'frames'),
      (boards.expand((b) => b.edges).length, 'arrow', 'arrows'),
      (boards.expand((b) => b.strokes).length, 'pen stroke', 'pen strokes'),
    ])
      if (n > 0) '$n ${n == 1 ? one : many}',
  ];
  if (parts.length < 2) return parts.join();
  return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}

/// Deletes the files of [boardIds] and returns them by path, for
/// [restoreBoardFiles]. Each stays in Older versions too; when a copy fails,
/// nothing is deleted. A save that is still running ends first, and what it
/// wrote is kept too.
Future<Map<String, Uint8List>> deleteBoardFiles(
  VaultStorage storage,
  Iterable<String> boardIds,
) async {
  final files = <String, Uint8List>{};
  for (final path in boardIds.map(boardPath)) {
    await inWriteTurn(storage, path, () async {
      if (!await storage.exists(path)) return;
      files[path] = await storage.readBytes(path);
      await keepSyncVersion(storage, path, files[path]!);
    });
  }
  for (final path in files.keys.toList()) {
    await inWriteTurn(storage, path, () async {
      if (!await storage.exists(path)) return;
      final now = await storage.readBytes(path);
      if (!listEquals(now, files[path])) {
        await keepSyncVersion(storage, path, now);
        files[path] = now;
      }
      await storage.delete(path);
    });
  }
  return files;
}

/// Puts back what [deleteBoardFiles] took. A board made there since stays.
Future<void> restoreBoardFiles(
  VaultStorage storage,
  Map<String, Uint8List> files,
) async {
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    await inWriteTurn(storage, path, () async {
      if (!await storage.exists(path)) await storage.writeBytes(path, bytes);
    });
  }
}
