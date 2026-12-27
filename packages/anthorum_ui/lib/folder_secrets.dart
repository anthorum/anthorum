import 'package:anthorum_core/anthorum_core.dart'
    show AgeNoMatch, AppPaths, FolderLock;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'anthorum_home.dart';
import 'keychain_fallback.dart';

/// What the saved password [name] opens, for the person: the names are keys of
/// the app's own.
String secretInWords(String name) {
  if (name.startsWith('ai-key:')) {
    return 'the key of the AI server "${name.substring('ai-key:'.length)}"';
  }
  if (name.startsWith('nextcloud-password-')) {
    return 'the password of your sync server';
  }
  if (name.startsWith('p2p-share-')) return 'the key of a share';
  if (name.startsWith('p2p-')) return 'the key of a paired device';
  return switch (name) {
    'github_token' => 'your GitHub sign-in',
    'olt-session' => 'your OpenLabTwin sign-in',
    _ => 'the saved password "$name"',
  };
}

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

  /// The folder's `System` directory in a test, which has no Anthorum folder.
  @visibleForTesting
  static String? system;

  static FolderLock? get _lock => switch (system) {
    final system? => FolderLock(system),
    null when AnthorumHome.active => FolderLock(AppPaths.current().support),
    null => null,
  };

  /// Forgets the unlocked key, as after a restart (tests).
  @visibleForTesting
  static void reset() {
    _key = null;
    _saved = {};
  }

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
  /// saved into the folder. False when the keychain did not answer, so what
  /// only it holds is not in the folder yet.
  static Future<bool> turnOn(String password) async {
    final lock = _lock;
    if (lock == null) return false;
    var kept = <String, String>{};
    var complete = true;
    try {
      kept = keychainEntries(await _keychain.readAll());
    } catch (error) {
      debugPrint('Secure storage readAll failed: $error');
      // The Mac build may not use the keychain at all: nothing is in there.
      complete = error is PlatformException && '${error.details}' == '-34018';
    }
    // What the keychain refused is in the fallback file, the only copy there.
    kept.addAll(await KeychainFallback.readAll());
    kept.removeWhere((name, _) => deviceOnly.contains(name));
    final key = await lock.turnOn(password, kept);
    await _write(keychainName, key);
    await _use(lock, key);
    return complete;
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

  /// Removes the password: saved passwords stay on this computer only. False
  /// when [current] is wrong. Throws, and leaves the lock as it was, when a
  /// password can't be kept here: the folder may hold its only copy.
  static Future<bool> turnOff(String current) async {
    final lock = _lock;
    if (lock == null || !lock.isOn) return false;
    try {
      final key = await lock.unlock(current);
      await lock.turnOff(
        key,
        keep: (all) async {
          for (final entry in all.entries) {
            // The app reads its own value first, the folder's can be older.
            final value = await _read(entry.key) ?? entry.value;
            await _write(entry.key, value);
            if (await _read(entry.key) != value) {
              throw StateError(
                'This computer could not keep ${secretInWords(entry.key)}, '
                'so the Anthorum password stays on.',
              );
            }
          }
        },
      );
    } on AgeNoMatch {
      return false;
    }
    _key = null;
    _saved = {};
    try {
      await _keychain.delete(key: keychainKey(keychainName));
    } catch (error) {
      debugPrint('Folder key not removed from the keychain: $error');
    }
    await KeychainFallback.forget(keychainName);
    return true;
  }

  /// Keeps the folder copy of [name] in step (a null value removes it). True
  /// when the folder has it now.
  static Future<bool> put(String name, String? value) async {
    final lock = _lock;
    final key = _key;
    if (lock == null || key == null || deviceOnly.contains(name)) return false;
    try {
      await lock.put(key, name, value);
      if (value == null || value.isEmpty) {
        _saved.remove(name);
      } else {
        _saved[name] = value;
      }
      return true;
    } catch (error) {
      debugPrint('Folder lock put "$name" failed: $error');
      return false;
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

  /// What this computer itself keeps: the file for what the keychain refuses
  /// (every write on the Mac build), or the keychain. In this order, as the
  /// keychain can still hold the value from before a refused write.
  static Future<String?> _read(String name) async {
    final refused = await KeychainFallback.read(name);
    if (refused != null) return refused;
    try {
      return await _keychain.read(key: keychainKey(name));
    } catch (_) {
      // Once more: null lets an older value take the place of this one.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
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
      await KeychainFallback.put(name, value);
      return;
    }
    await KeychainFallback.forget(name);
  }
}
