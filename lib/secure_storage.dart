import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'folder_secrets.dart';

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
/// answer (a copied folder on a new computer) comes from it.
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
    String? value;
    try {
      value = await super.read(
        key: key,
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
        key: key,
        value: value,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    } catch (error) {
      _log('write', key, error);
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
        key: key,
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
    await FolderSecrets.put(key, null);
  }
}
