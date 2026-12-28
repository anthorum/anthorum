import 'dart:io';

import 'package:anthorum/app_mobile/add_to_note_flow.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';
import '../support/temp_dir.dart';

class _Host extends FlowHost implements AddToNoteHost {
  _Host(super.context, super.workspace);

  @override
  void applyMagic(MagicRequest request) {}
  @override
  void trackSave(
    String label,
    String path,
    Future<void> work, {
    void Function()? retry,
    String? vaultId,
    String? done,
  }) {}
}

void main() {
  testWidgets('two files of one name attached at once stay two files', (
    tester,
  ) async {
    final workspace = StillWorkspace(MemoryVault());
    addTearDown(workspace.dispose);
    final host = _Host((await flowHost(tester, workspace)).context, workspace);
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('attach-');
      addTearDown(() => deleteTempDir(dir));
      File file(String folder) => File('${dir.path}/$folder/list.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync(folder);
      final flow = AddToNoteFlow(host);
      final paths = await Future.wait([
        flow.attachFile(file('a')),
        flow.attachFile(file('b')),
      ]);
      expect(paths.toSet(), hasLength(2));
    });
  });

  testWidgets('the same file attached twice stays one file', (tester) async {
    final workspace = StillWorkspace(MemoryVault());
    addTearDown(workspace.dispose);
    final host = _Host((await flowHost(tester, workspace)).context, workspace);
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('attach-');
      addTearDown(() => deleteTempDir(dir));
      final file = File('${dir.path}/manual.txt')..writeAsStringSync('boiler');
      final flow = AddToNoteFlow(host);
      final first = await flow.attachFile(file);
      await host.pendingAttach.remove(first)!.readAsBytes();
      await workspace.vault!.storage.writeText(first!, 'boiler');
      expect(await flow.attachFile(file), first);
      expect(host.pendingAttach, isEmpty);
    });
  });
}
