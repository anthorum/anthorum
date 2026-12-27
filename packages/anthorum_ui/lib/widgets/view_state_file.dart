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

  /// What it held, once it could be read after all.
  Object? _late;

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

  /// Writes one after the other, so an earlier state never lands last. [merge]
  /// makes the state to write from one that could not be read before.
  Future<void> write(Object? json, {Object? Function(Object? kept)? merge}) {
    var bytes = utf8.encode(jsonEncode(json));
    // Asked for without knowing what the file holds.
    final unknown = _unread;
    return _writes = _writes.then((_) async {
      try {
        if (_unread) {
          _late = await read();
        }
        if (unknown && !_unread && _late != null && merge != null) {
          bytes = utf8.encode(jsonEncode(merge(_late)));
        }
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
