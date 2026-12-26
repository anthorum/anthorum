import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps macOS from slowing the app down (App Nap) while it works with its
/// window hidden. The computer may still go to sleep. Other systems: nothing.
class StayAwake {
  StayAwake._();

  static const _channel = MethodChannel('org.anthorum.app/awake');

  static int _jobs = 0;

  /// Runs [job] at full speed. Jobs are counted: the system is told when the
  /// first one starts and when the last one ends.
  static Future<T> during<T>(String reason, Future<T> Function() job) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return job();
    return _held(reason, job);
  }

  static Future<T> _held<T>(String reason, Future<T> Function() job) async {
    if (_jobs++ == 0) unawaited(_tell('begin', reason));
    try {
      return await job();
    } finally {
      if (--_jobs == 0) unawaited(_tell('end'));
    }
  }

  static Future<void> _tell(String method, [String? reason]) async {
    try {
      await _channel.invokeMethod<void>(method, reason);
    } catch (error) {
      // Without the system's help the job is only slower.
      debugPrint('Stay awake not $method: $error');
    }
  }
}
