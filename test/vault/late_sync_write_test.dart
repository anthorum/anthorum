import 'dart:async';
import 'dart:io';

import 'package:anthorum/write_turns.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Its first page write waits for [hold].
class _HangingOnce extends LocalVaultStorage {
  _HangingOnce(super.root);
  final hold = Completer<void>();
  final waiting = Completer<void>();

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path == 'notes/a.typ' && !waiting.isCompleted) {
      waiting.complete();
      await hold.future;
    }
    await super.writeBytes(path, bytes);
  }
}

void main() {
  test('a write that hung when the vault was left does not land on what the '
      'next opening wrote', () async {
    final folder = await Directory.systemTemp.createTemp('late');
    addTearDown(() => folder.delete(recursive: true));
    final first = _HangingOnce(folder), second = LocalVaultStorage(folder);
    await second.writeText('notes/a.typ', 'start\n');

    // A line goes on top of what the file holds, as a sync and a task tick do.
    Future<void> add(VaultStorage storage, String line) =>
        inWriteTurn(storage, 'notes/a.typ', () async {
          final now = await storage.readText('notes/a.typ');
          await storage.writeText('notes/a.typ', '$now$line\n');
        });

    final late = add(first, 'from the sync');
    await first.waiting.future;
    // The vault is opened again and a line is added there.
    final typed = add(second, 'typed after');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    first.hold.complete();
    await Future.wait([late, typed]);

    expect(
      await second.readText('notes/a.typ'),
      allOf(contains('from the sync'), contains('typed after')),
    );
  });
}
