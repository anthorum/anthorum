import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Ledger rows that the vault has not taken yet. They go in before the next
/// row of the same ledger; with `keep` they also wait in the app's own folder,
/// so that a later start writes them.
class EnrichLedgerRetry {
  final Map<String, List<String>> _pending = {};
  final _read = <String>{};

  /// Whether a row of [owner] still waits for a ledger below [directory].
  bool waiting(String owner, String directory) =>
      _pending.keys.any((key) => key.startsWith('$owner\n$directory/'));

  /// [owner] is the vault. Answers what stopped the writing, or null.
  Future<Object?> append(
    String ledger,
    List<EnrichFeedback> events,
    Future<void> Function(String row) write, {
    String owner = '',
    bool keep = false,
  }) async {
    final key = '$owner\n$ledger';
    final file = keep ? await _file(key) : null;
    if (file != null && !_read.contains(key)) {
      try {
        if (file.existsSync()) {
          _pending[key] = [...file.readAsLinesSync(), ...?_pending[key]];
        }
        _read.add(key);
      } on FileSystemException {
        // Read again with the next row.
      }
    }
    final rows = [...?_pending[key], for (final e in events) jsonEncode(e)];
    var done = 0;
    Object? failure;
    try {
      for (; done < rows.length; done++) {
        await write(rows[done]);
      }
      _pending.remove(key);
    } catch (error) {
      failure = error;
      final start = rows.length - done > 500 ? rows.length - 500 : done;
      _pending[key] = rows.sublist(start);
    }
    // A file not read yet is not replaced: its rows are still to be written.
    if (file != null && _read.contains(key)) _keep(file, _pending[key]);
    return failure;
  }

  Future<File?> _file(String key) async {
    try {
      final support = await getApplicationSupportDirectory();
      final name = sha1.convert(utf8.encode(key));
      return File('${support.path}/unsaved/answers-$name.jsonl');
    } on Exception catch (_) {
      return null; // No folder of its own: the rows wait in memory.
    }
  }

  void _keep(File file, List<String>? rows) {
    try {
      if (rows != null) {
        writeFileAtomicSync(file, utf8.encode('${rows.join('\n')}\n'));
      } else if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException {
      // The rows still wait in memory.
    }
  }
}
