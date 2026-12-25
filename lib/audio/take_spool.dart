import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

TakeSpool? _app;

/// [appTakeSpool] once it was asked for, which opening a vault does.
TakeSpool? get readyTakeSpool => _app;

/// The app's own folder for recordings that are not in the vault yet, or null
/// where the device has none.
Future<TakeSpool?> appTakeSpool() async {
  try {
    return _app ??= TakeSpool(
      Directory('${(await getApplicationSupportDirectory()).path}/recordings'),
    );
  } catch (_) {
    return null;
  }
}

/// Keeps the sound of a recording in the app's own folder from its first
/// second until its note is in the vault. A save that fails, or an app closed
/// in the middle, then loses nothing: the next start saves what is [left].
class TakeSpool {
  TakeSpool(this.folder);

  final Directory folder;

  /// One start of the app never takes what it is still working on itself.
  final _start = DateTime.now().microsecondsSinceEpoch;

  String _prefix(String vaultId) =>
      sha1.convert(utf8.encode(vaultId)).toString().substring(0, 12);

  /// A new part of a recording for the vault [vaultId], begun at [startedAt].
  SpooledTake begin(String vaultId, DateTime startedAt) => SpooledTake._(
    File(
      '${folder.path}/${_prefix(vaultId)}-$_start-'
      '${startedAt.microsecondsSinceEpoch}.part',
    ),
    startedAt,
  );

  /// What earlier starts left for this vault, the oldest first.
  Future<List<SpooledTake>> left(String vaultId) async {
    if (!await folder.exists()) return const [];
    final name = RegExp('^${_prefix(vaultId)}-(\\d+)-(\\d+)\\.part\$');
    return [
      await for (final item in folder.list())
        if (item is File)
          if (name.firstMatch(item.uri.pathSegments.last) case final match?
              when match[1] != '$_start')
            SpooledTake._(
              item,
              DateTime.fromMicrosecondsSinceEpoch(int.parse(match[2]!)),
            ),
    ]..sort((a, b) => a.startedAt.compareTo(b.startedAt));
  }
}

/// The file of one part of a recording.
class SpooledTake {
  SpooledTake._(this.file, this.startedAt);

  final File file;
  final DateTime startedAt;
  RandomAccessFile? _open;
  bool _failed = false;

  /// Written at once, without a queue: a few kB, some times a second.
  void add(List<int> chunk) {
    if (_failed) return;
    try {
      if (_open == null) {
        file.parent.createSync(recursive: true);
        _open = file.openSync(mode: FileMode.writeOnlyAppend);
      }
      _open!.writeFromSync(chunk);
    } on FileSystemException {
      // The recording goes on in memory.
      _failed = true;
    }
  }

  void close() {
    try {
      _open?.closeSync();
    } on FileSystemException {
      // Nothing more to write.
    }
    _open = null;
  }

  /// The recording is in the vault, or the person threw it away.
  void drop() {
    close();
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      // The next start finds it in the vault and drops it.
    }
  }
}
