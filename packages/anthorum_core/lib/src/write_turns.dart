import 'dart:async';

import 'nfc.dart';
import 'storage.dart';

/// A storage that hands everything on to [inner] and is the same vault: a turn
/// taken through it counts for [inner] too.
abstract interface class SameVaultStorage {
  VaultStorage get inner;
}

/// Per folder, not per opening: a write that hung when the vault was left
/// would otherwise land on what the next opening wrote.
final _turns = <Object, Map<String, Future<void>>>{};

/// Runs [body] while no other turn on the same file runs. Who compares a file
/// with what they know and then writes it takes a turn around both: an editor
/// save and a sync download could each replace the text that the other had
/// written since it looked.
///
/// Turns don't nest: [body] must not take one on the same file. Keep network
/// calls out of it, because a save may be waiting.
Future<T> inWriteTurn<T>(
  VaultStorage storage,
  String path,
  Future<T> Function() body,
) async {
  var vault = storage;
  while (vault is SameVaultStorage) {
    vault = (vault as SameVaultStorage).inner;
  }
  final folder = vault.syncIdentity;
  final turns = _turns[folder] ??= {};
  final key = nfcPath(path);
  final before = turns[key];
  final done = Completer<void>();
  final mine = turns[key] = done.future;
  try {
    await before;
    return await body();
  } finally {
    if (identical(turns[key], mine)) turns.remove(key);
    if (turns.isEmpty && identical(_turns[folder], turns)) {
      _turns.remove(folder);
    }
    done.complete();
  }
}

/// Runs [write], which makes the file [path], unless there is one by then: a
/// sync can bring it at any moment. False when it was there already.
Future<bool> createInTurn(
  VaultStorage storage,
  String path,
  Future<void> Function() write,
) => inWriteTurn(storage, path, () async {
  if (await storage.exists(path)) return false;
  await write();
  return true;
});
