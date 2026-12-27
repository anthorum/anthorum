import 'dart:async';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/secure_storage.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// The device's password store gave no answer, so nobody knows what it holds.
class PasswordStoreSilent implements Exception {
  const PasswordStoreSilent();

  @override
  String toString() => 'The password store of this device did not answer.';
}

/// The keys of the connections with other devices.
///
/// Both devices make the key at the same moment, so one that can't keep it
/// can't take the pairing back: the other already counts on it. Such a key
/// works until the app closes, and the person is told ([onFault]).
abstract final class PairSecrets {
  static const _secure = SafeSecureStorage();

  /// What this device could not keep.
  static final _thisRun = <String, String>{};

  /// Tells the person that [doing] went wrong. Set by the home screen; without
  /// it a fault is only in the app log.
  static void Function(String doing, Object error)? onFault;

  static void fault(String doing, Object error, StackTrace stack) {
    unawaited(AppLog.instance?.record(doing, error, stack));
    onFault?.call(doing, error);
  }

  /// How long the device's password store gets: it may be asking the person to
  /// unlock it.
  @visibleForTesting
  static Duration patience = const Duration(minutes: 1);

  static Future<String?> read(String key) async => (await readOrSay(key)).value;

  /// [read], and whether the password store failed or never answered: no value
  /// then doesn't mean that none is saved.
  static Future<({String? value, bool failed})> readOrSay(String key) async {
    if (_thisRun[key] case final value?) return (value: value, failed: false);
    return _secure
        .readOrSay(key: key)
        .timeout(patience, onTimeout: () => (value: null, failed: true));
  }

  static Future<void> write(String key, String value) async {
    try {
      await _secure.write(key: key, value: value);
      _thisRun.remove(key);
    } on SecretNotKept catch (error, stack) {
      _thisRun[key] = value;
      fault('keep the key of a connection', error, stack);
    }
  }

  /// [value] works until the app closes; what the store holds stays.
  static void writeForThisRun(String key, String value) {
    _thisRun[key] = value;
    fault(
      'keep the key of a connection',
      const PasswordStoreSilent(),
      StackTrace.current,
    );
  }

  /// Whether the last [write] of [key] outlives the app.
  static bool kept(String key) => !_thisRun.containsKey(key);

  static Future<void> delete(String key) async {
    _thisRun.remove(key);
    await _secure.delete(key: key);
  }
}
