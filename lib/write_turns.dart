import 'dart:async';

import 'nfc.dart';
import 'package:anthorum_ui/vault_storage.dart';

/// Per opened vault: a write that hangs in a closed one holds up nothing.
final _turns = Expando<Map<String, Future<void>>>();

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
  final turns = _turns[storage] ??= {};
  final key = nfcPath(path);
  final before = turns[key];
  final done = Completer<void>();
  final mine = turns[key] = done.future;
  try {
    await before;
    return await body();
  } finally {
    if (identical(turns[key], mine)) turns.remove(key);
    done.complete();
  }
}
