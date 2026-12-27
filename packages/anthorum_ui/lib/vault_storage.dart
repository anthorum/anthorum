import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter/services.dart';
import 'package:anthorum_core/storage.dart';

export 'package:anthorum_core/storage.dart'
    show
        LocalVaultStorage,
        CompositeVaultStorage,
        NewerVaultFormat,
        VaultStorage,
        VaultStorageEntry,
        tempFileStamp,
        validateVaultPath,
        vaultFormat,
        vaultFormatPath,
        writeFileAtomic;

String? userHome([Map<String, String>? env]) {
  final environment = env ?? Platform.environment;
  return environment['HOME'] ?? environment['USERPROFILE'];
}

class AndroidTreeSelection {
  const AndroidTreeSelection({required this.uri, required this.name});

  final String uri;
  final String name;
}

/// Zone key: file work done with it set to true goes ahead of a running sync
/// on Android, where all writes of a vault wait in one line.
const urgentStorage = #anthorumUrgentStorage;

class AndroidTreeVaultStorage extends VaultStorage {
  AndroidTreeVaultStorage({required this.uri, required this.name});

  static const channel = MethodChannel('org.anthorum.app/saf');
  static final _appends = <(String, String), Future<void>>{};

  static Future<void> startSyncForeground({String? detail}) =>
      channel.invokeMethod<void>('startSyncForeground', {'detail': ?detail});

  static Future<void> updateSyncForeground({String? detail}) =>
      channel.invokeMethod<void>('updateSyncForeground', {'detail': ?detail});

  static Future<void> stopSyncForeground() =>
      channel.invokeMethod<void>('stopSyncForeground');

  /// One WorkManager catch-up run ~1 min after backgrounding.
  static Future<void> scheduleBackgroundSoon() =>
      channel.invokeMethod<void>('scheduleBackgroundSoon');

  static Future<void> cancelBackgroundSoon() =>
      channel.invokeMethod<void>('cancelBackgroundSoon');

  // ponytail: Dart-side watchdog only. A stalled DocumentsProvider call ties
  // up one of SafBridge's four read threads (or its single write thread)
  // until app restart. Per-call native watchdogs if that recurs in practice.
  static Duration safCallTimeout = const Duration(seconds: 120);

  static Future<T> invoke<T>(Future<T> call, String op) async {
    try {
      return await call.timeout(safCallTimeout);
    } on TimeoutException {
      throw PlatformException(
        code: 'saf_timeout',
        message: 'Folder provider did not respond: $op',
      );
    }
  }

  final String uri;
  final String name;

  @override
  String get syncIdentity => uri;

  Future<void> acquireSync() =>
      channel.invokeMethod<void>('acquireSync', args());
  Future<void> releaseSync() =>
      channel.invokeMethod<void>('releaseSync', args());

  Future<bool> hasAccess() async =>
      await channel.invokeMethod<bool>('hasAccess', args()) ?? false;

  Future<void> persistAccess() =>
      channel.invokeMethod<void>('persistAccess', args());

  Future<void> deleteRoot() =>
      invoke(channel.invokeMethod<void>('deleteRoot', args()), 'deleteRoot');

  Future<void> releaseAccess() => invoke(
    channel.invokeMethod<void>('releaseAccess', args()),
    'releaseAccess',
  );

  static Future<AndroidTreeSelection?> pick() async {
    final result = await channel.invokeMapMethod<String, Object?>('pickTree');
    if (result == null) return null;
    return AndroidTreeSelection(
      uri: result['uri']! as String,
      name: result['name']! as String,
    );
  }

  Map<String, Object?> args([Map<String, Object?> values = const {}]) => {
    'uri': uri,
    if (Zone.current[urgentStorage] == true) 'urgent': true,
    ...values,
  };

  @override
  Future<bool> exists(String path) async =>
      await invoke<bool?>(
        channel.invokeMethod<bool>('exists', args({'path': path})),
        'exists',
      ) ??
      false;

  @override
  Future<void> createDirectory(String path) async {
    await checkVaultFormat();
    await invoke(
      channel.invokeMethod<void>('createDirectory', args({'path': path})),
      'createDirectory',
    );
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => _list('list', path: path, recursive: recursive);

  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => _list('listNow', path: path, recursive: recursive);

  Future<List<VaultStorageEntry>> _list(
    String method, {
    required String path,
    required bool recursive,
  }) async {
    final values = await invoke(
      channel.invokeListMethod<Map<Object?, Object?>>(
        method,
        args({'path': path, 'recursive': recursive}),
      ),
      method,
    );
    return (values ?? const <Map<Object?, Object?>>[])
        .map(
          (value) => VaultStorageEntry(
            path: value['path']! as String,
            isDirectory: value['isDirectory']! as bool,
            size: value['size'] as int?,
            modified: value['modified'] == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(
                    value['modified']! as int,
                  ),
          ),
        )
        .toList();
  }

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final value = await invoke(
      channel.invokeMapMethod<Object?, Object?>('stat', args({'path': path})),
      'stat',
    );
    if (value == null) return null;
    return VaultStorageEntry(
      path: path,
      isDirectory: value['isDirectory']! as bool,
      size: value['size'] as int?,
      modified: value['modified'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(value['modified']! as int),
    );
  }

  @override
  Future<Uint8List> readBytes(String path) async =>
      await invoke<Uint8List?>(
        channel.invokeMethod<Uint8List>('read', args({'path': path})),
        'read',
      ) ??
      Uint8List(0);

  @override
  Future<bool> existsNow(String path) async =>
      await invoke<bool?>(
        channel.invokeMethod<bool>('existsNow', args({'path': path})),
        'existsNow',
      ) ??
      false;

  @override
  Future<Uint8List> readBytesNow(String path) async =>
      await invoke<Uint8List?>(
        channel.invokeMethod<Uint8List>('readNow', args({'path': path})),
        'readNow',
      ) ??
      Uint8List(0);

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    guardNoteWrite(path, bytes);
    await checkVaultFormat();
    final marker = await markIndexDirty(path);
    final call = channel.invokeMethod<void>(
      'write',
      args({'path': path, 'bytes': Uint8List.fromList(bytes)}),
    );
    try {
      await invoke(call, 'write');
    } on PlatformException catch (error) {
      if (error.code == 'saf_timeout' && marker != null) {
        unawaited(() async {
          try {
            await call;
            await commitIndexWrite(marker, path);
          } catch (_) {
            // Leave the marker dirty if the provider or marker write fails.
          }
        }());
      }
      rethrow;
    }
    forgetVaultFormat(path);
    await commitIndexWrite(marker, path);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    final key = (uri, path);
    final previous = _appends[key];
    final done = Completer<void>();
    _appends[key] = done.future;
    final result = Completer<void>();
    Future<void> run() async {
      if (previous != null) {
        try {
          await previous.timeout(safCallTimeout);
        } on TimeoutException {
          // Not written, and said so. The next one still waits for the first.
          result.completeError(
            PlatformException(
              code: 'saf_timeout',
              message: 'An earlier write to this file has not ended',
            ),
          );
          await previous;
          done.complete();
          if (identical(_appends[key], done.future)) _appends.remove(key);
          return;
        }
      }
      try {
        await checkVaultFormat();
        await _appendBytes(path, bytes, (error, stack) {
          result.completeError(error, stack);
        });
        if (!result.isCompleted) result.complete();
      } catch (error, stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      } finally {
        done.complete();
        if (identical(_appends[key], done.future)) _appends.remove(key);
      }
    }

    unawaited(run());
    return result.future;
  }

  Future<void> _appendBytes(
    String path,
    List<int> bytes,
    void Function(Object, StackTrace) reportTimeout,
  ) async {
    if (path.endsWith('.typ')) {
      final existing = await exists(path) ? await readBytes(path) : <int>[];
      guardNoteWrite(path, [...existing, ...bytes]);
    }
    final marker = await markIndexDirty(path);
    final call = channel.invokeMethod<void>(
      'append',
      args({'path': path, 'bytes': Uint8List.fromList(bytes)}),
    );
    try {
      if (!await _waitForAppendWrite(call, 'append', reportTimeout)) return;
    } on PlatformException {
      // Some document providers reject "wa"; retain the read/write fallback.
      final existing = await exists(path) ? await readBytes(path) : <int>[];
      final combined = [...existing, ...bytes];
      guardNoteWrite(path, combined);
      final write = channel.invokeMethod<void>(
        'write',
        args({'path': path, 'bytes': Uint8List.fromList(combined)}),
      );
      if (!await _waitForAppendWrite(write, 'write', reportTimeout)) return;
    }
    await commitIndexWrite(marker, path);
  }

  Future<bool> _waitForAppendWrite(
    Future<void> call,
    String operation,
    void Function(Object, StackTrace) reportTimeout,
  ) async {
    try {
      await invoke(call, operation);
      return true;
    } on PlatformException catch (error, stack) {
      if (error.code != 'saf_timeout') rethrow;
      reportTimeout(error, stack);
      // Keep the queue occupied until the provider's outcome is known.
      try {
        await call;
        return true;
      } catch (_) {
        // The caller already received the timeout; leave the marker dirty.
        return false;
      }
    }
  }

  @override
  Future<void> delete(String path) async {
    await checkVaultFormat();
    await invoke(
      channel.invokeMethod<void>('delete', args({'path': path})),
      'delete',
    );
    forgetVaultFormat(path);
  }

  @override
  Future<void> deleteEmptyDirectory(String path) async {
    await checkVaultFormat();
    await invoke(
      channel.invokeMethod<void>('deleteEmptyDirectory', args({'path': path})),
      'deleteEmptyDirectory',
    );
  }

  @override
  Future<String> hash(String path) async => (await invoke<String?>(
    channel.invokeMethod<String>('hash', args({'path': path})),
    'hash',
  ))!;
}

/// Where device-local bookkeeping (vault lock, sync trace) lives. It never
/// syncs, so on a SAF vault it goes to app storage: there every vault write
/// queues on one thread, and at startup the lock write took 7.6 s and the
/// trace append ~8 s behind the scan (A24). Other storages keep it in the
/// vault's own `.anthorum/`.
Future<VaultStorage> deviceLocalStorage(VaultStorage storage) async {
  if (storage is CompositeVaultStorage) storage = storage.main;
  if (storage is! AndroidTreeVaultStorage) return storage;
  final id = sha1.convert(utf8.encode(storage.uri)).toString();
  final cached = _deviceLocal[id];
  if (cached != null) return cached;
  final Directory support;
  try {
    support = await getApplicationSupportDirectory();
  } on MissingPluginException {
    return storage; // hosts without path_provider (tests) keep it in-vault
  }
  return _deviceLocal[id] = LocalVaultStorage(
    Directory('${support.path}/vault-local/$id'),
  );
}

final _deviceLocal = <String, VaultStorage>{};
