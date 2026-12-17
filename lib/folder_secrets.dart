import 'package:anthorum_core/anthorum_core.dart'
    show AgeNoMatch, AppPaths, FolderLock;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'anthorum_home.dart';
import 'secure_storage.dart';

/// Saved passwords inside the Anthorum folder, locked with one Anthorum
/// password (docs/app-folders.md → Passwords, level 1).
///
/// Every saved password (sync, GitHub, AI keys, lab sign-in) still goes to
/// the computer's keychain; with the lock on it is also written, encrypted,
/// to `System/passwords.age`, so a copy of the folder carries it. The
/// unlocked folder key sits in the keychain too: the password is asked once
/// per computer. A read the keychain cannot answer falls back to the folder.
abstract final class FolderSecrets {
  /// Keychain entry that holds the unlocked folder key.
  static const keychainName = 'anthorum-folder-key';
  static const _keychain = FlutterSecureStorage();

  /// Entries that name this computer and must not travel with a copy: the
  /// folder key itself and the peer-to-peer device key.
  static const deviceOnly = {keychainName, 'p2p-node-key'};

  static String? _key;
  static Map<String, String> _saved = {};

  static FolderLock? get _lock =>
      AnthorumHome.active ? FolderLock(AppPaths.current().support) : null;

  /// The folder has an Anthorum password.
  static bool get isOn => _lock?.isOn ?? false;

  /// The lock is on but this computer has not been given the password yet.
  static bool get needsUnlock => isOn && _key == null;

  /// A password saved in the folder, once unlocked.
  static String? saved(String name) =>
      _key == null || deviceOnly.contains(name) ? null : _saved[name];

  /// Opens the folder with the key this computer kept, when it fits.
  static Future<void> load() async {
    final lock = _lock;
    if (lock == null || !lock.isOn) return;
    final kept = await _read(keychainName);
    if (await lock.opens(kept)) await _use(lock, kept!);
  }

  /// Opens the folder with [password]; false when it is wrong.
  static Future<bool> unlock(String password) async {
    final lock = _lock;
    if (lock == null || !lock.isOn) return false;
    try {
      final key = await lock.unlock(password);
      await _write(keychainName, key);
      await _use(lock, key);
      return true;
    } on AgeNoMatch {
      return false;
    }
  }

  /// Sets the Anthorum password and copies every password this computer
  /// saved into the folder.
  static Future<void> turnOn(String password) async {
    final lock = _lock;
    if (lock == null) return;
    var kept = <String, String>{};
    try {
      kept = keychainEntries(await _keychain.readAll());
    } catch (error) {
      debugPrint('Secure storage readAll failed: $error');
    }
    kept.removeWhere((name, _) => deviceOnly.contains(name));
    final key = await lock.turnOn(password, kept);
    await _write(keychainName, key);
    await _use(lock, key);
  }

  /// Changes the Anthorum password; false when [current] is wrong.
  static Future<bool> changePassword(String current, String next) async {
    final lock = _lock;
    if (lock == null || !lock.isOn) return false;
    try {
      final key = await lock.unlock(current);
      await lock.changePassword(key, next);
      await _write(keychainName, key);
      await _use(lock, key);
      return true;
    } on AgeNoMatch {
      return false;
    }
  }

  /// Removes the password: saved passwords stay in this computer's keychain
  /// only. False when [current] is wrong.
  static Future<bool> turnOff(String current) async {
    final lock = _lock;
    if (lock == null || !lock.isOn) return false;
    try {
      final key = await lock.unlock(current);
      final all = await lock.turnOff(key);
      for (final entry in all.entries) {
        await _write(entry.key, entry.value);
      }
      await _keychain.delete(key: keychainKey(keychainName));
    } on AgeNoMatch {
      return false;
    } catch (error) {
      debugPrint('Folder lock turn off: $error');
    }
    _key = null;
    _saved = {};
    return true;
  }

  /// Keeps the folder copy of [name] in step (a null value removes it).
  static Future<void> put(String name, String? value) async {
    final lock = _lock;
    final key = _key;
    if (lock == null || key == null || deviceOnly.contains(name)) return;
    try {
      await lock.put(key, name, value);
      if (value == null || value.isEmpty) {
        _saved.remove(name);
      } else {
        _saved[name] = value;
      }
    } catch (error) {
      debugPrint('Folder lock put "$name" failed: $error');
    }
  }

  static Future<void> _use(FolderLock lock, String key) async {
    try {
      _saved = await lock.readAll(key);
      _key = key;
    } catch (error) {
      debugPrint('Folder lock read failed: $error');
    }
  }

  static Future<String?> _read(String name) async {
    try {
      return await _keychain.read(key: keychainKey(name));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _write(String name, String value) async {
    try {
      await _keychain.write(key: keychainKey(name), value: value);
    } catch (error) {
      debugPrint('Secure storage write "$name" failed: $error');
    }
  }
}
