import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/storage.dart' show writeFileAtomic;

import '../diagnostics/app_log.dart';

/// A small JSON file with how this device shows something. It never syncs and
/// is worth no message: a file that can't be read counts as empty, one that
/// can't be written is logged and tried again with the next change.
class ViewStateFile {
  ViewStateFile(this.file);

  final File file;
  Future<void> _writes = Future.value();

  Future<Object?> read() async {
    try {
      return jsonDecode(await file.readAsString());
    } on FileSystemException catch (_) {
      return null; // Not made yet.
    } on FormatException catch (_) {
      return null;
    }
  }

  /// Writes one after the other, so an earlier state never lands last.
  Future<void> write(Object? json) {
    final bytes = utf8.encode(jsonEncode(json));
    return _writes = _writes.then((_) async {
      try {
        await writeFileAtomic(file, bytes);
      } catch (error, stack) {
        await AppLog.instance?.record('keep how a page looks', error, stack);
      }
    });
  }
}
