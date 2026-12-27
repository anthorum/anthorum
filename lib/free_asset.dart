import 'dart:typed_data';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/write_turns.dart';
import 'package:flutter/foundation.dart' show listEquals;

/// Writes [bytes] under the first name of [name] (called with 1, 2, 3 …) that
/// is free or already holds the same, and returns it. A file that a page may
/// show is never written over.
Future<String> writeFreeAsset(
  VaultStorage storage,
  String Function(int number) name,
  Uint8List bytes,
) async {
  for (var number = 1; ; number++) {
    final path = name(number);
    final mine = await inWriteTurn(storage, path, () async {
      if (await storage.exists(path)) {
        return listEquals(await storage.readBytes(path), bytes);
      }
      await storage.writeBytes(path, bytes);
      return true;
    });
    if (mine) return path;
  }
}

/// [source] with every quoted path in [moved] under its new name, all in one
/// pass: a new name can be another file's old one.
String withMovedPaths(String source, Map<String, String> moved) => moved.isEmpty
    ? source
    : source.replaceAllMapped(
        RegExp('/(${moved.keys.map(RegExp.escape).join('|')})"'),
        (match) => '/${moved[match[1]]}"',
      );

/// [path] with [number] before its extension; the path itself for 1.
String numberedPath(String path, int number) {
  if (number == 1) return path;
  final dot = path.lastIndexOf('.');
  return dot <= path.lastIndexOf('/')
      ? '$path-$number'
      : '${path.substring(0, dot)}-$number${path.substring(dot)}';
}
