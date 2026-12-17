import 'dart:io';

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
    await FolderSecrets.put(key, null);
  }
}
