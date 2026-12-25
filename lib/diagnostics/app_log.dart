import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Uncaught errors from anywhere in the app, as JSON lines in the app support
/// folder (#45). Same bounds as `.anthorum/sync_trace.jsonl`: past [maxBytes]
/// it keeps the newest half. Diagnostics must never break the app, so every
/// failure here is swallowed.
class AppLog {
  AppLog(this.file);

  static const maxBytes = 512 * 1024;

  /// Set by [installAppLog]; null in tests and before startup.
  static AppLog? instance;

  /// Failures from before [instance] was set, written once it is.
  static final _early = <(String, Object, StackTrace?)>[];

  /// Records a failure of the start itself, when the log may not be open yet.
  static void recordEarly(String source, Object error, [StackTrace? stack]) {
    final log = instance;
    if (log == null) {
      _early.add((source, error, stack));
    } else {
      unawaited(log.record(source, error, stack));
    }
  }

  final File file;
  Future<void> _tail = Future<void>.value();

  Future<void> record(String source, Object error, StackTrace? stack) {
    final line = jsonEncode({
      'at': DateTime.now().toIso8601String(),
      'source': source,
      'error': '$error',
      if (stack != null) 'stack': '$stack',
    });
    return _tail = _tail.then((_) => _append(line)).catchError((_) {});
  }

  Future<void> _append(String line) async {
    if (await file.exists() && await file.length() > maxBytes) {
      final bytes = await file.readAsBytes();
      var start = bytes.length - maxBytes ~/ 2;
      while (start < bytes.length && bytes[start] != 10) {
        start++;
      }
      final shorter = File('${file.path}.new');
      await shorter.writeAsBytes(
        bytes.sublist(start < bytes.length ? start + 1 : bytes.length),
        flush: true,
      );
      await shorter.rename(file.path);
    }
    await file.writeAsBytes(
      utf8.encode('$line\n'),
      mode: FileMode.append,
      flush: true,
    );
  }
}

/// Routes framework and uncaught async errors into [AppLog] as well as the
/// default reporting.
void installAppLog(File file) {
  final log = AppLog.instance = AppLog(file);
  for (final (source, error, stack) in AppLog._early) {
    unawaited(log.record(source, error, stack));
  }
  AppLog._early.clear();
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    unawaited(log.record('flutter', details.exception, details.stack));
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(log.record('platform', error, stack));
    debugPrint('Uncaught: $error');
    return true;
  };
}
