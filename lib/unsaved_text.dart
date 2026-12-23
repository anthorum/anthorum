import 'dart:convert';
import 'dart:io';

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

  /// One start of the app never replaces what an earlier one left behind.
  final _start = DateTime.now().microsecondsSinceEpoch;

  String _prefix(String vaultId) =>
      sha1.convert(utf8.encode(vaultId)).toString().substring(0, 12);

  File _file(String vaultId, String path) => File(
    '${folder.path}/${_prefix(vaultId)}-$_start-'
    '${sha1.convert(utf8.encode(path))}.json',
  );

  /// In one go, without a wait in between.
  void keep(String vaultId, UnsavedText page) {
    folder.createSync(recursive: true);
    final file = _file(vaultId, page.path);
    final half = File('${file.path}.tmp');
    half.writeAsStringSync(
      jsonEncode({'path': page.path, 'text': page.text, 'known': page.known}),
      flush: true,
    );
    half.renameSync(file.path);
  }

  void drop(String vaultId, String path) {
    final file = _file(vaultId, path);
    if (file.existsSync()) file.deleteSync();
  }

  /// What was left for this vault, the oldest first.
  Future<List<(File, UnsavedText)>> left(String vaultId) async {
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
      } catch (_) {
        // Not readable: nothing to bring back.
      }
    }
    return out;
  }
}
