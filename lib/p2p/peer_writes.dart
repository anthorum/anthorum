import 'dart:async';

/// What paired devices wrote into the open vault, handed over once the burst
/// has settled. [take] gets the files, so an open page shows the new text and
/// the index catches up.
class PeerWrites {
  PeerWrites(this.take);

  final Future<void> Function(Set<String> paths) take;

  static const settle = Duration(seconds: 2);

  final _paths = <String>{};
  Timer? _timer;

  void add(String path) {
    _paths.add(path);
    _timer?.cancel();
    _timer = Timer(settle, () {
      final paths = {..._paths};
      _paths.clear();
      unawaited(take(paths));
    });
  }

  /// Drops what waits: its vault is closing.
  void cancel() {
    _timer?.cancel();
    _paths.clear();
  }
}
