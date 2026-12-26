import 'dart:typed_data';

/// One picture of the vault, read once: a widget that is built again with the
/// same path keeps its bytes. A picture that was not there, or could not be
/// read, is asked for again at the next build, because a page often syncs
/// before its picture.
class KeptPicture {
  String? _path;
  Future<Uint8List?>? _bytes;

  Future<Uint8List?>? of(
    String? path,
    Future<Uint8List?> Function(String path)? read,
  ) {
    if (path == null || read == null) return _bytes = _path = null;
    if (path == _path && _bytes != null) return _bytes;
    _path = path;
    late final Future<Uint8List?> bytes;
    void forget() {
      if (identical(_bytes, bytes)) _bytes = null;
    }

    bytes = read(path).then(
      (found) {
        if (found == null || found.isEmpty) forget();
        return found;
      },
      onError: (Object _) {
        forget();
        return null;
      },
    );
    return _bytes = bytes;
  }
}
