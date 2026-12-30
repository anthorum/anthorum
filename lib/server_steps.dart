// Feature: sync_versions
/// Which server versions of a file this device replaced or took over, so that
/// a paired device's copy of an older one never wins over a newer one. Local
/// only: `.anthorum/` is never synced or served.
library;

import 'dart:async';
import 'dart:convert';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/vault_storage.dart';

import 'nfc.dart';
import 'write_turns.dart';

const serverStepsPath = '.anthorum/server_steps.json';
const _newest = 500;

/// This device replaced or took over the versions [from] of [path] on the
/// server and stood at [to] with the text [hash] afterwards. Neither is there
/// after a deletion, or once another text went between paired devices.
typedef ServerStep = ({
  String path,
  List<String> from,
  String? to,
  String? hash,
});

/// Where this device stands with [path]; null when it has no steps for it.
ServerStep? standing(List<ServerStep> steps, String path) {
  final key = nfcPath(path);
  for (var i = steps.length - 1; i >= 0; i--) {
    if (steps[i].path == key) return steps[i];
  }
  return null;
}

/// Whether this device left the version [etag] of [path] behind: some step
/// replaced it, and neither that step nor a later one came back to it.
bool replaced(List<ServerStep> steps, String path, String etag) {
  final key = nfcPath(path);
  for (var i = steps.length - 1; i >= 0; i--) {
    final step = steps[i];
    if (step.path != key) continue;
    if (step.to == etag) return false;
    if (step.from.contains(etag)) return true;
  }
  return false;
}

/// The steps on disk, the oldest first; none when the file is damaged or
/// missing.
Future<List<ServerStep>> loadServerSteps(VaultStorage storage) async {
  try {
    if (!await storage.exists(serverStepsPath)) return [];
    return [
      for (final row
          in jsonDecode(await storage.readText(serverStepsPath)) as List)
        (
          path: (row as Map)['path'] as String,
          from: (row['from'] as List).cast<String>().toList(),
          to: row['to'] as String?,
          hash: row['hash'] as String?,
        ),
    ];
  } on Object catch (error, stack) {
    unawaited(AppLog.instance?.record('read server steps', error, stack));
    return [];
  }
}

/// Other texts went to or came from a paired device ([hashes] by path): this
/// device no longer stands at the server's version. When a person puts that version's text
/// back later, it is their choice and not an old copy.
Future<void> leaveServerVersions(
  VaultStorage storage,
  Map<String, String> hashes,
) async {
  if (hashes.isEmpty) return;
  final steps = await loadServerSteps(storage);
  final left = <ServerStep>[
    for (final MapEntry(key: path, value: hash) in hashes.entries)
      if (standing(steps, path) case final mine?
          when mine.to != null && mine.hash != hash)
        (path: mine.path, from: const [], to: null, hash: null),
  ];
  if (left.isNotEmpty) await addServerSteps(storage, left);
}

Future<void> addServerSteps(VaultStorage storage, List<ServerStep> steps) =>
    inWriteTurn(storage, serverStepsPath, () async {
      final all = [...await loadServerSteps(storage), ...steps];
      await storage.writeText(
        serverStepsPath,
        jsonEncode([
          for (final step in all.skip(
            all.length > _newest ? all.length - _newest : 0,
          ))
            {
              'path': step.path,
              'from': step.from,
              'to': step.to,
              'hash': step.hash,
            },
        ]),
      );
    });
