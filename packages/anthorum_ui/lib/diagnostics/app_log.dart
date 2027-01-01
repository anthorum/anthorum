import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/storage.dart' show writeFileAtomic;
import 'package:flutter/foundation.dart';

/// [text] with every web address cut down to its site. The rest can hold a
/// secret: a private calendar, a sign-in, a shared page.
String withoutAddresses(String text) => text.replaceAllMapped(
  RegExp(
    r'''((?:https?|webcal|wss?):/+)(?:[^\s/?#"'<>]*@)?([^\s/?#"'<>,;)]*)([^\s"'<>]*)''',
    caseSensitive: false,
  ),
  (match) {
    final rest = match[3]!;
    // A sentence goes on after the address.
    final end = RegExp(r'[.,;:)\]]*$').firstMatch(rest)![0]!;
    return '${match[1]}${match[2]}'
        '${rest.length > end.length && rest != '/' ? '/…$end' : rest}';
  },
);

/// Uncaught errors from anywhere in the app, as JSON lines in the app support
/// folder (#45). Same bounds as `.anthorum/sync_trace.jsonl`: past [maxBytes]
/// it keeps the newest half. Diagnostics must never break the app, so every
/// failure here is swallowed.
class AppLog {
  AppLog(this.file);

  static const maxBytes = 512 * 1024;

  /// Set by [installAppLog]; null in tests and before startup.
  static AppLog? instance;

  /// Also hears every failure: the error reports of a test version.
  static void Function(String source, Object error, StackTrace? stack)?
  listener;

  /// For [listener] only: a failure that would fill the log, such as a sync
  /// that is tried again every few seconds.
  static void tell(String source, Object error, StackTrace? stack) {
    try {
      listener?.call(source, error, stack);
    } catch (failure) {
      // Diagnostics must never break the app.
      debugPrint('No report: $failure');
    }
  }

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
    tell(source, error, stack);
    return write(source, error, stack);
  }

  /// Like [record], for a failure that [listener] has heard of already.
  Future<void> write(String source, Object error, StackTrace? stack) {
    final line = jsonEncode({
      'at': DateTime.now().toIso8601String(),
      'source': withoutAddresses(source),
      'error': withoutAddresses('$error'),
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
      await writeFileAtomic(
        file,
        bytes.sublist(start < bytes.length ? start + 1 : bytes.length),
      );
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
