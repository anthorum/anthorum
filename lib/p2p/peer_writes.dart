import 'dart:async';

import 'package:anthorum_ui/diagnostics/app_log.dart';

/// What paired devices wrote into the open vault, handed over once the burst
/// has settled. [take] gets the files, so an open page shows the new text and
/// the index catches up.
class PeerWrites {
  PeerWrites(this.take);

  final Future<void> Function(Set<String> paths) take;

  static const settle = Duration(seconds: 2);

  final _paths = <String>{};
  Timer? _timer;
  int _generation = 0;

  void add(String path) {
    _paths.add(path);
    _timer?.cancel();
    _timer = Timer(settle, () {
      final generation = _generation;
      final paths = {..._paths};
      _paths.clear();
      unawaited(
        take(paths).catchError((Object error, StackTrace stack) {
          if (generation == _generation) _paths.addAll(paths);
          unawaited(AppLog.instance?.record('peer-writes', error, stack));
        }),
      );
    });
  }

  /// Drops what waits: its vault is closing.
  void cancel() {
    _generation++;
    _timer?.cancel();
    _paths.clear();
  }
}
