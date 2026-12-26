import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

/// The SHA-256 of [bytes]. That of a big file is counted beside the screen's
/// thread, which would stand still for as long as it takes.
Future<String> sha256Of(List<int> bytes) async =>
    bytes.length < PartialFiles.minBytes
    ? '${sha256.convert(bytes)}'
    : await _sha256Apart(bytes);

/// Of its own, so the isolate is sent only the bytes.
Future<String> _sha256Apart(List<int> bytes) =>
    Isolate.run(() => '${sha256.convert(bytes)}');

/// Big files that are only partly here: what a paired device sent, or what
/// this device fetched from one, before the connection broke. The next try
/// goes on from there. They lie in the app's own folder, outside every vault.
abstract final class PartialFiles {
  /// From this size on a file between paired devices can be continued.
  static const minBytes = 4 * 1024 * 1024;

  /// Nobody comes back for a file that waited this long.
  static const _keep = Duration(days: 3);

  @visibleForTesting
  static Future<Directory> Function() folder = _appFolder;

  static Future<Directory> _appFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/partial');

  static var _swept = false;

  /// The file for [content] (a hash or a version) to or from the device
  /// [peer]. It need not exist yet.
  static Future<File> of(String peer, String content) async {
    final all = await (await folder()).create(recursive: true);
    if (!_swept) {
      _swept = true;
      await _sweep(all);
    }
    final directory = await _ofPeer(all, peer).create();
    return File(
      '${directory.path}/${sha256.convert(utf8.encode(content))}.part',
    );
  }

  static Directory _ofPeer(Directory all, String peer) =>
      Directory('${all.path}/${sha256.convert(utf8.encode(peer))}');

  /// The device [peer] was removed: nothing of its files is continued.
  static Future<void> removeAllOf(String peer) async {
    try {
      await _ofPeer(await folder(), peer).delete(recursive: true);
    } on FileSystemException {
      // None there, or still open on Windows: the sweep takes it later.
    }
  }

  static Future<int> lengthOf(File part) async =>
      await part.exists() ? await part.length() : 0;

  /// Writes [body] into [part] from byte [at] on. Whatever arrived stays when
  /// [body] breaks off. False when it goes past [limit].
  ///
  /// A try that still hangs on a dead connection does no harm: its bytes are
  /// the same ones at the same places.
  static Future<bool> add(
    File part,
    int at,
    Stream<List<int>> body, {
    required int limit,
  }) async {
    final out = await part.open(mode: FileMode.append);
    try {
      await out.setPosition(at);
      var end = at;
      await for (final chunk in body) {
        end += chunk.length;
        if (end > limit) return false;
        await out.writeFrom(chunk);
      }
      return true;
    } finally {
      await out.close();
    }
  }

  static Future<void> remove(File part) async {
    try {
      await part.delete();
    } on FileSystemException {
      // Gone, or still open on Windows: the sweep takes it later.
    }
  }

  static Future<void> _sweep(Directory directory) async {
    final cutoff = DateTime.now().subtract(_keep);
    try {
      await for (final entry in directory.list(recursive: true)) {
        if (entry is File && (await entry.lastModified()).isBefore(cutoff)) {
          await remove(entry);
        }
      }
    } on FileSystemException {
      // The next start tries again.
    }
  }
}
