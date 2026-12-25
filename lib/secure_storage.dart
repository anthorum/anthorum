import 'dart:io';

import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart' show AppPaths, corruptCopyOf;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'folder_secrets.dart';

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

/// [FlutterSecureStorage] that never throws.
///
/// On Linux the keyring can be locked, missing (no default keyring, as on a
/// fresh MX Linux / Xfce session) or hold a stale entry; the plugin then
/// fails every call. A failed read returns null and a failed write or delete
/// is logged, so the app runs without saved logins instead of aborting at
/// start-up.
///
/// With the Anthorum password on ([FolderSecrets]), every write and delete
/// also reaches the folder's locked copy, and a read the keychain cannot
/// answer (a copied folder on a new computer) comes from it. A test copy
/// keeps its entries apart ([keychainKey]).
class SafeSecureStorage extends FlutterSecureStorage {
  const SafeSecureStorage();

  static void _log(String op, String key, Object error) =>
      debugPrint('Secure storage $op "$key" failed: $error');

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    // Present only when the keychain refused the last write: newer than what
    // the keychain still holds.
    final refused = await KeychainFallback.read(key);
    if (refused != null) return refused;
    String? value;
    try {
      value = await super.read(
        key: keychainKey(key),
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    } catch (error) {
      _log('read', key, error);
    }
    return value ?? FolderSecrets.saved(key);
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    try {
      await super.write(
        key: keychainKey(key),
        value: value,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      // The keychain has it now; an older copy in the fallback file goes.
      await KeychainFallback.forget(key);
    } catch (error) {
      _log('write', key, error);
      await KeychainFallback.put(key, value);
    }
    await FolderSecrets.put(key, value);
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    try {
      await super.delete(
        key: keychainKey(key),
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    } catch (error) {
      _log('delete', key, error);
    }
    await KeychainFallback.forget(key);
    await FolderSecrets.put(key, null);
  }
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

  /// Saves [value] for [key]; a null or empty value removes it.
  static Future<void> put(String key, String? value) async {
    final file = _file;
    if (file == null) return;
    await _serial(() async {
      try {
        // A copy: what could not be written must not look saved.
        final values = {...await _load(file)};
        final name = keychainKey(key);
        if (value == null || value.isEmpty) {
          if (values.remove(name) == null) return;
        } else {
          if (values[name] == value) return;
          values[name] = value;
        }
        await _write(file, values);
        _cache = values;
      } catch (error) {
        debugPrint('Saving "$key" outside the keychain failed: $error');
      }
    });
  }

  static Future<void> forget(String key) async {
    final file = _file;
    if (file == null) return;
    // Cheap when the file never held it: no write.
    if (await read(key) == null) return;
    await put(key, null);
  }

  static Future<void> _write(File file, Map<String, String> values) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    // Owner-only before any secret is written into it.
    await temp.writeAsString('');
    if (!Platform.isWindows) {
      final chmod = await Process.run('chmod', ['600', temp.path]);
      if (chmod.exitCode != 0) {
        await temp.delete();
        throw FileSystemException('chmod 600 failed', temp.path);
      }
    }
    await temp.writeAsString(jsonEncode(values), flush: true);
    await temp.rename(file.path);
  }
}
