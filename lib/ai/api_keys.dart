import 'dart:convert';
import 'dart:io';

import '../secure_storage.dart';

import 'package:anthorum_core/anthorum_core.dart' show AppPaths, corruptCopyOf;

const _storage = SafeSecureStorage();

Future<String?> readApiKey(String connectionId) =>
    _storage.read(key: 'ai-key:$connectionId');

Future<void> writeApiKey(String connectionId, String? key) async {
  final value = key?.trim();
  if (value == null || value.isEmpty) {
    await _storage.delete(key: 'ai-key:$connectionId');
  } else {
    await _storage.write(key: 'ai-key:$connectionId', value: value);
  }
  // The Mac's background scripts (screenshots) run without the app and
  // cannot read its keychain items without a prompt; they read this file.
  if (Platform.isMacOS && !Platform.environment.containsKey('FLUTTER_TEST')) {
    await mirrorWorkerKey(connectionId, value);
  }
}

Future<void> _mirroring = Future.value();

/// Keeps `keys.json` ({connection id: key}, owner-only, never synced) in
/// step with the keys saved in the app, for the workers. It lives in the
/// machine folder ([AppPaths.keys]), never in the Anthorum folder, so a copy
/// of that folder carries no plain key. A null or empty key removes the entry.
/// One change at a time: two keys saved at once must both land.
Future<void> mirrorWorkerKey(
  String connectionId,
  String? key, {
  String? supportDir,
  Future<ProcessResult> Function(String, List<String>) runProcess = Process.run,
}) {
  final result = _mirroring.then(
    (_) => _mirrorWorkerKey(connectionId, key, supportDir, runProcess),
  );
  _mirroring = result.then<void>((_) {}, onError: (_) {});
  return result;
}

Future<void> _mirrorWorkerKey(
  String connectionId,
  String? key,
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
  if (key == null || key.isEmpty) {
    if (keys.remove(connectionId) == null && !await file.exists()) return;
  } else {
    keys[connectionId] = key;
  }
  await file.parent.create(recursive: true);
  final temp = File('${file.path}.tmp');
  // Owner-only before the key is written into it.
  await temp.writeAsString('');
  if (!Platform.isWindows) {
    final chmod = await runProcess('chmod', ['600', temp.path]);
    if (chmod.exitCode != 0) {
      await temp.delete();
      throw ProcessException(
        'chmod',
        ['600', temp.path],
        '${chmod.stderr}',
        chmod.exitCode,
      );
    }
  }
  await temp.writeAsString(
    const JsonEncoder.withIndent('  ').convert(keys),
    flush: true,
  );
  await temp.rename(file.path);
}
