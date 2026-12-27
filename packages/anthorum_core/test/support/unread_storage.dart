import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';

/// The files whose path [unread] names are there and can't be read now.
class UnreadStorage extends LocalVaultStorage {
  UnreadStorage(super.root);

  bool Function(String path) unread = (_) => false;

  @override
  Future<Uint8List> readBytes(String path) async {
    if (unread(path)) throw FileSystemException('In use', path);
    return super.readBytes(path);
  }

  @override
  Future<String> readText(String path) async {
    if (unread(path)) throw FileSystemException('In use', path);
    return super.readText(path);
  }
}
