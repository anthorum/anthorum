import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_core/storage.dart' show writeFileAtomicSync;
import 'package:crypto/crypto.dart';

/// The text of an open page that is not in the vault yet, and what the file
/// held when the typing began.
typedef UnsavedText = ({String path, String text, List<String> known});

/// Keeps the open page's text in the app's own folder while the app is out of
/// view, until the vault has it.
///
/// A vault in a shared folder is slow while a sync writes, and the person can
/// swipe the app away a second after typing: the save in the queue is lost
/// then. This file has no queue and is written before the app goes away.
class UnsavedTextStore {
  UnsavedTextStore(this.folder);

  final Directory folder;

  /// One start of the app, and one opening of a vault, never replaces what an
  /// earlier one left behind.
  var _start = DateTime.now().microsecondsSinceEpoch;

  /// Leaves what is kept so far to [left]: it is neither replaced nor dropped.
  void startAnew() =>
      _start = max(_start + 1, DateTime.now().microsecondsSinceEpoch);

  String _prefix(String vaultId) =>
      sha1.convert(utf8.encode(vaultId)).toString().substring(0, 12);

  File _file(String vaultId, String path) => File(
    '${folder.path}/${_prefix(vaultId)}-$_start-'
    '${sha1.convert(utf8.encode(path))}.json',
  );

  /// In one go, without a wait in between.
  void keep(String vaultId, UnsavedText page) {
    writeFileAtomicSync(
      _file(vaultId, page.path),
      utf8.encode(
        jsonEncode({'path': page.path, 'text': page.text, 'known': page.known}),
      ),
    );
  }

  void drop(String vaultId, String path) {
    final file = _file(vaultId, path);
    if (file.existsSync()) file.deleteSync();
  }

  /// What was left for this vault, the oldest first.
  /// [onUnread] is told of a file that can't be read now; it stays.
  Future<List<(File, UnsavedText)>> left(
    String vaultId, {
    void Function()? onUnread,
  }) async {
    if (!await folder.exists()) return const [];
    final files = [
      await for (final item in folder.list())
        if (item is File &&
            item.path.endsWith('.json') &&
            item.uri.pathSegments.last.startsWith('${_prefix(vaultId)}-'))
          item,
    ]..sort((a, b) => a.path.compareTo(b.path));
    final out = <(File, UnsavedText)>[];
    for (final file in files) {
      try {
        final json = jsonDecode(await file.readAsString()) as Map;
        out.add((
          file,
          (
            path: json['path'] as String,
            text: json['text'] as String,
            known: (json['known'] as List).cast<String>(),
          ),
        ));
      } on FileSystemException {
        onUnread?.call();
      } catch (_) {
        // Damaged: nothing to bring back.
      }
    }
    return out;
  }
}
