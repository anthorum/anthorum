import 'dart:typed_data';

import 'package:anthorum/screenshot_import.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/journal_vault.dart';

class _Storage extends MemoryVaultStorage {
  var pageWrites = 0;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    // The page is made, then its text fails to arrive.
    if (path.startsWith('screenshots/') && ++pageWrites == 2) {
      throw StateError('refused');
    }
    await super.writeBytes(path, bytes);
  }
}

void main() {
  test('a picture whose page failed can be imported again', () async {
    final storage = _Storage();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = Vault.withStorage(storage);
    addTearDown(workspace.dispose);
    Future<bool> save() => saveScreenshot(
      workspace,
      storage,
      bytes: Uint8List.fromList([1, 2, 3]),
      extension: 'png',
      title: 'Map',
      day: '2026-12-24',
    );
    await expectLater(save(), throwsStateError);
    expect(await save(), isTrue);
    expect(await save(), isFalse);
  });
}
