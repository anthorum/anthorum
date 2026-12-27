import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'folder_secrets.dart';
import 'keychain_fallback.dart';

export 'keychain_fallback.dart';

/// [FlutterSecureStorage] that does not throw the plugin's errors.
///
/// On Linux the keyring can be locked, missing (no default keyring, as on a
/// fresh MX Linux / Xfce session) or hold a stale entry; the plugin then
/// fails every call. A failed read returns null and a failed delete is logged,
/// so the app runs without saved logins instead of aborting at start-up. A
/// write throws [SecretNotKept] only when nothing here kept the value.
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
  }) async => (await readOrSay(
    key: key,
    iOptions: iOptions,
    aOptions: aOptions,
    lOptions: lOptions,
    webOptions: webOptions,
    mOptions: mOptions,
    wOptions: wOptions,
  )).value;

  /// [read], and whether the keychain failed: no value then doesn't mean that
  /// none is saved.
  Future<({String? value, bool failed})> readOrSay({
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
    if (refused != null) return (value: refused, failed: false);
    String? value;
    var failed = false;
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
      failed = true;
    }
    value ??= FolderSecrets.saved(key);
    return (value: value, failed: failed && value == null);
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
    var kept = false;
    var older = false;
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
      kept = await KeychainFallback.forget(key);
      older = !kept;
    } catch (error) {
      _log('write', key, error);
      kept = await KeychainFallback.put(key, value);
    }
    await FolderSecrets.put(key, value);
    if (kept) return;
    if (older) throw const SecretNotKept();
    // The folder's copy counts only when no older value is read before it.
    final read = await readOrSay(key: key);
    if ((read.value ?? '') != (value ?? '')) throw const SecretNotKept();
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
