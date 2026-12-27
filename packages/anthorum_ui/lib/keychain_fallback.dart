/// Keychain names of this copy of the app, and the file that stands in for a
/// keychain that refuses.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show AppPaths, corruptCopyOf, writeFileAtomic;
import 'package:flutter/foundation.dart';

/// A test copy of the app beside the real one (`ANTHORUM_INSTANCE=<name>`,
/// tool/persona_audit/desktop_round.py), or null for the real app.
String? appInstance([Map<String, String>? environment]) {
  final name = (environment ?? Platform.environment)['ANTHORUM_INSTANCE']
      ?.trim();
  return name == null || name.isEmpty ? null : name;
}

/// The keychain entry name for [key]. The Windows and macOS keychains belong
/// to the user, not to an Anthorum folder, so a test copy keeps its entries
/// under its own prefix: it must never read or overwrite the real app's
/// logins or share its peer-to-peer device key.
String keychainKey(String key, [Map<String, String>? environment]) {
  final instance = appInstance(environment);
  return instance == null ? key : 'instance-$instance/$key';
}

/// [all] keychain entries as this copy sees them: a test copy only its own,
/// without the prefix; the real app none of a test copy's.
Map<String, String> keychainEntries(
  Map<String, String> all, [
  Map<String, String>? environment,
]) {
  final instance = appInstance(environment);
  if (instance == null) {
    return {
      for (final e in all.entries)
        if (!e.key.startsWith('instance-')) e.key: e.value,
    };
  }
  final prefix = 'instance-$instance/';
  return {
    for (final e in all.entries)
      if (e.key.startsWith(prefix)) e.key.substring(prefix.length): e.value,
  };
}

/// Nothing on this device took a password: not the keychain, not the file that
/// stands in for it, not the locked copy in the Anthorum folder. It would be
/// gone after a restart.
class SecretNotKept implements Exception {
  const SecretNotKept();

  /// Written for the person.
  @override
  String toString() =>
      'This device could not keep the password or key. Check that the disk is '
      'not full, then try again.';
}

/// Saved passwords the keychain refused, in an owner-only file on this
/// computer (`<machine folder>/secrets.json`, never in the Anthorum folder or
/// a vault).
///
/// The Mac build is signed ad hoc, without a team or keychain access group,
/// so the data protection keychain refuses every write (errSecMissingEntitlement)
/// and nothing was kept between launches: the Nextcloud password was gone
/// after a restart (sync stopped, the Sync page said "not configured") and the
/// peer-to-peer device key changed on every launch (paired devices saw a new,
/// unknown device). A Linux session without a keyring had the same gap.
/// Phones have no machine folder and keep using their keystore.
abstract final class KeychainFallback {
  /// The folder for the file; null uses the machine folder (tests set it).
  @visibleForTesting
  static String? directory;

  static Map<String, String>? _cache;
  static Future<void> _queue = Future.value();

  static File? get _file {
    // Tests never touch the real machine folder unless they point it away.
    if (directory == null && Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    final dir = directory ?? AppPaths.resolve()?.machine;
    return dir == null ? null : File('$dir/secrets.json');
  }

  /// Forgets what was read, so the next call reads the file again (tests).
  @visibleForTesting
  static void reset() => _cache = null;

  static Future<Map<String, String>> _load(File file) async {
    final cached = _cache;
    if (cached != null) return cached;
    final values = <String, String>{};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) throw const FormatException('Not a map');
      for (final e in decoded.entries) {
        if (e.key is String && e.value is String) {
          values[e.key as String] = e.value as String;
        }
      }
    } on PathNotFoundException {
      // Nothing saved here yet.
    } on FormatException catch (error) {
      // The next save would write over it: keep it beside the new file.
      final kept = corruptCopyOf(file);
      await file.rename(kept.path);
      debugPrint('Saved passwords unreadable, kept as ${kept.path}: $error');
    }
    return _cache = values;
  }

  /// One read-modify-write at a time: two saves in a row must both land.
  static Future<T> _serial<T>(Future<T> Function() body) {
    final result = _queue.then((_) => body());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  static Future<String?> read(String key) async {
    final file = _file;
    if (file == null) return null;
    try {
      return await _serial(() async => (await _load(file))[keychainKey(key)]);
    } on FileSystemException catch (error) {
      debugPrint('Reading "$key" outside the keychain failed: $error');
      return null;
    }
  }

  /// Everything saved here that this copy of the app may see.
  static Future<Map<String, String>> readAll() async {
    final file = _file;
    if (file == null) return const {};
    return _serial(() async => keychainEntries(await _load(file)));
  }

  /// Saves [value] for [key]; a null or empty value removes it. False when
  /// there is no file for it here or it could not be written.
  static Future<bool> put(String key, String? value) async {
    final file = _file;
    if (file == null) return false;
    return _serial(() async {
      try {
        // A copy: what could not be written must not look saved.
        final values = {...await _load(file)};
        final name = keychainKey(key);
        if (value == null || value.isEmpty) {
          if (values.remove(name) == null) return true;
        } else {
          if (values[name] == value) return true;
          values[name] = value;
        }
        await _write(file, values);
        _cache = values;
        return true;
      } catch (error) {
        debugPrint('Saving "$key" outside the keychain failed: $error');
        return false;
      }
    });
  }

  /// False when an older value is still in the file.
  static Future<bool> forget(String key) async {
    // Cheap when the file never held it: no write.
    if (await read(key) == null) return true;
    return put(key, null);
  }

  static Future<void> _write(File file, Map<String, String> values) =>
      writeFileAtomic(file, utf8.encode(jsonEncode(values)), ownerOnly: true);
}
