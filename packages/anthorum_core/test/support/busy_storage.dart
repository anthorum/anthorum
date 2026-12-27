import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/write_turns.dart';

/// Another writer of this app saves [text] at [path] right after the file was
/// read for the first time (from [after] reads on). It takes its turn, as every
/// save does.
class BusyStorage extends LocalVaultStorage {
  BusyStorage(super.root, this.path, this.text);

  final String path;
  final String Function(String now) text;
  Future<void>? saved;

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await super.readBytes(path);
    if (path == this.path && saved == null) {
      saved = Future.value();
      saved = inWriteTurn(this, path, () async {
        await super.writeText(path, text(await super.readText(path)));
      });
      // Time for a writer that does not wait.
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return bytes;
  }
}
