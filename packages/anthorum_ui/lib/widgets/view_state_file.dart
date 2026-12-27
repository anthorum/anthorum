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

  /// There and not readable: what it holds is not replaced.
  bool _unread = false;

  Future<Object?> read() async {
    try {
      final bytes = await file.readAsBytes();
      _unread = false;
      return jsonDecode(utf8.decode(bytes));
    } on PathNotFoundException catch (_) {
      return null; // Not made yet.
    } on FileSystemException catch (_) {
      _unread = true;
      return null;
    } on FormatException catch (_) {
      return null;
    }
  }

  /// Writes one after the other, so an earlier state never lands last.
  Future<void> write(Object? json) {
    final bytes = utf8.encode(jsonEncode(json));
    return _writes = _writes.then((_) async {
      try {
        // Readable again: what is shown now is newer than what it holds.
        if (_unread) await read();
        if (_unread &&
            await FileSystemEntity.type(file.path) !=
                FileSystemEntityType.notFound) {
          return;
        }
        _unread = false;
        await writeFileAtomic(file, bytes);
      } catch (error, stack) {
        await AppLog.instance?.record('keep how a page looks', error, stack);
      }
    });
  }
}
