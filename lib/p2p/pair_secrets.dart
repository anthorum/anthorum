import 'dart:async';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/secure_storage.dart';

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

  static Future<String?> read(String key) async =>
      _thisRun[key] ?? await _secure.read(key: key);

  static Future<void> write(String key, String value) async {
    try {
      await _secure.write(key: key, value: value);
      _thisRun.remove(key);
    } on SecretNotKept catch (error, stack) {
      _thisRun[key] = value;
      fault('keep the key of a connection', error, stack);
    }
  }

  static Future<void> delete(String key) async {
    _thisRun.remove(key);
    await _secure.delete(key: key);
  }
}
