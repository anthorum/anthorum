import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';

/// The order of steps when a computer asks the app to quit (Cmd+Q, the last
/// window, a log-out). The app ends after three seconds, also when the vault
/// is slower; only a save that was refused keeps it open for an answer.
class ExitRequest {
  ExitRequest({
    required this.save,
    required this.quitUnsaved,
    required this.shutdown,
  });

  /// Writes the open page; false when the vault refused it.
  final Future<bool> Function() save;

  /// Asks the person whether to quit although the page is not in the vault.
  final Future<bool> Function() quitUnsaved;
  final Future<void> Function() shutdown;

  static const _patience = Duration(seconds: 3);

  Future<AppExitResponse>? _answer;

  /// The answer for the system. A second request while the first still runs
  /// gets the same one; after "Cancel" the next request starts again.
  Future<AppExitResponse> answer() => _answer ??= _run();

  Future<AppExitResponse> _run() async {
    var saved = true;
    final work = save().then((ok) async {
      saved = ok;
      if (ok) await shutdown();
    });
    await _bounded(work);
    if (saved) return AppExitResponse.exit;
    if (!await quitUnsaved()) {
      _answer = null;
      return AppExitResponse.cancel;
    }
    await _bounded(shutdown());
    return AppExitResponse.exit;
  }

  Future<void> _bounded(Future<void> work) async {
    try {
      await work.timeout(_patience);
    } catch (error, stack) {
      debugPrint('Desktop shutdown did not finish: $error\n$stack');
    }
  }
}
