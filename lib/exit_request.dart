import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';

import 'diagnostics/error_reports.dart';
import 'exit_limit.dart';
import 'online_access.dart';

/// The order of steps when a computer asks the app to quit (Cmd+Q, the last
/// window, a log-out). The app ends after three seconds, also when the vault
/// is slower; only a save that was refused keeps it open for an answer, and a
/// box that is online may take five seconds more to close.
/// Closing the engine can hang after that, so [endWithin] bounds it too.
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

  /// Called once, when the answer is "quit" and all work here is done or given
  /// up: the process must be gone after this time.
  /// A test has its own: this one would end the test's process.
  @visibleForTesting
  static void Function(Duration limit) endWithin = (limit) {
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      endProcessWithin(limit);
    }
  };

  static const _patience = Duration(seconds: 3);
  static const _engineLimit = Duration(seconds: 2);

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
    if (saved) return _exit();
    if (!await quitUnsaved()) {
      _answer = null;
      return AppExitResponse.cancel;
    }
    await _bounded(shutdown());
    return _exit();
  }

  Future<AppExitResponse> _exit() async {
    unawaited(ErrorReports.instance.closed());
    // Has a limit of its own, and takes no time while it is off.
    await OnlineAccess.instance?.close();
    endWithin(_engineLimit);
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
