import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/secure_storage.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:anthorum_core/anthorum_core.dart'
    show AppPaths, corruptCopyOf, writeFileAtomic;

const _storage = SafeSecureStorage();

/// The address [url] as keys are kept under it. `key_name` in
/// tool/app_paths.py makes the same name for the workers.
String _keyName(String id, String url) =>
    '$id ${url.trim().replaceFirst(RegExp(r'/+$'), '')}';

/// Whether a key saved for the server [id] at [url] is the one at [other].
bool sameApiKey(String id, String url, String other) =>
    _keyName(id, url) == _keyName(id, other);

/// A key belongs to a server at one address: another server that gets the same
/// id, from a pack or another vault, never gets the key.
String _entry(String id, String url) => 'ai-key:${_keyName(id, url)}';

/// The key's entry before it was kept with the address.
String _oldEntry(String id) => 'ai-key:$id';

/// Set when [claimOldApiKeys] has run on this device.
const _claimed = 'ai-keys-have-addresses';

/// What this device holds for the server [id] at [url].
///
/// `failed`: the keychain did not answer. `old`: there is a key from before
/// keys were kept with their address, and which server it was for is not known.
Future<({String? key, bool failed, bool old})> readApiKey(
  String id,
  String url,
) async {
  final (:value, :failed) = await _storage.readOrSay(key: _entry(id, url));
  return (
    key: value,
    failed: failed,
    old:
        value == null &&
        !failed &&
        await _storage.read(key: _oldEntry(id)) != null,
  );
}

/// Saves [key] for the server [id] at [url]; null or empty removes it.
Future<void> writeApiKey(String id, String url, String? key) async {
  final value = key?.trim();
  if (value == null || value.isEmpty) {
    await _storage.delete(key: _entry(id, url));
  } else {
    await _storage.write(key: _entry(id, url), value: value);
  }
  await _storage.delete(key: _oldEntry(id));
  if (_mirrors) await mirrorWorkerKey(_keyName(id, url), value, old: id);
}

/// The Mac's background scripts (screenshots) run without the app and cannot
/// read its keychain items without a prompt; they read `keys.json`.
bool get _mirrors =>
    Platform.isMacOS && !Platform.environment.containsKey('FLUTTER_TEST');

Future<bool>? _claiming;

/// Gives the keys saved before they were kept with their address to
/// [servers], the servers of the vault that is open, so that the background
/// scripts go on working. Once per device: a server that comes later never gets
/// an old key.
Future<void> claimOldApiKeys(
  Iterable<({String id, String url})> servers, {
  String? supportDir,
}) async {
  if (servers.isEmpty) return;
  var done = false;
  try {
    done = await (_claiming ??= _claimOldApiKeys(servers.toList(), supportDir));
  } finally {
    if (!done) _claiming = null; // Tried again at the next call.
  }
}

/// False when the keychain did not answer.
Future<bool> _claimOldApiKeys(
  List<({String id, String url})> servers,
  String? supportDir,
) async {
  final (:value, :failed) = await _storage.readOrSay(key: _claimed);
  if (value != null || failed) return !failed;
  final mirrors = _mirrors || supportDir != null;
  for (final (:id, :url) in servers) {
    final old = await _storage.readOrSay(key: _oldEntry(id));
    if (old.failed) return false;
    final key = old.value;
    // A key entered since with the address is the newer one.
    final known = await _storage.readOrSay(key: _entry(id, url));
    if (known.failed) return false;
    if (key != null && known.value == null) {
      await _storage.write(key: _entry(id, url), value: key);
    }
    if (mirrors) {
      await mirrorWorkerKey(
        _keyName(id, url),
        known.value ?? key,
        old: id,
        keepOld: true,
        supportDir: supportDir,
      );
    }
    if (key != null) await _storage.delete(key: _oldEntry(id));
  }
  await _storage.write(key: _claimed, value: '1');
  return true;
}

/// Forgets that the old keys were claimed, as after a restart (tests).
@visibleForTesting
void resetClaimedApiKeys() => _claiming = null;

Future<void> _mirroring = Future.value();

/// Keeps `keys.json` ({[name]: key}, owner-only, never synced) in
/// step with the keys saved in the app, for the workers. It lives in the
/// machine folder ([AppPaths.keys]), never in the Anthorum folder, so a copy
/// of that folder carries no plain key. A null or empty key removes the entry.
/// One change at a time: two keys saved at once must both land.
///
/// The entry [old], from before keys were kept with their address, goes. With
/// [keepOld] it stays, for scripts installed before that (newer ones don't read
/// it beside a [name]), and its key takes the place of a missing [key].
Future<void> mirrorWorkerKey(
  String name,
  String? key, {
  String? old,
  bool keepOld = false,
  String? supportDir,
  Future<ProcessResult> Function(String, List<String>) runProcess = Process.run,
}) {
  final result = _mirroring.then(
    (_) => _mirrorWorkerKey(name, key, old, keepOld, supportDir, runProcess),
  );
  _mirroring = result.then<void>((_) {}, onError: (_) {});
  return result;
}

Future<void> _mirrorWorkerKey(
  String name,
  String? key,
  String? old,
  bool keepOld,
  String? supportDir,
  Future<ProcessResult> Function(String, List<String>) runProcess,
) async {
  final dir = supportDir ?? AppPaths.resolve()?.machine;
  if (dir == null) return;
  final file = File('$dir/keys.json');
  var keys = <String, Object?>{};
  try {
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) throw const FormatException('Not a map');
    keys = decoded.cast<String, Object?>();
  } on PathNotFoundException {
    // The first key.
  } on FormatException {
    await file.rename(corruptCopyOf(file).path);
  }
  final before = switch (old) {
    null => null,
    final old => keepOld ? keys[old] : keys.remove(old),
  };
  if (keepOld) {
    key ??= switch (keys[name] ?? before) {
      final String kept => kept,
      _ => null,
    };
    if (key == null && before == null) return;
  }
  if (key == null || key.isEmpty) {
    if (keys.remove(name) == null && !await file.exists()) return;
  } else {
    keys[name] = key;
  }
  await writeFileAtomic(
    file,
    utf8.encode(const JsonEncoder.withIndent('  ').convert(keys)),
    ownerOnly: true,
    runProcess: runProcess,
  );
}
