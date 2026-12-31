import 'dart:io';

import 'package:anthorum/app_mobile/add_to_note_flow.dart';
import 'package:anthorum/app_mobile/audio_flow.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';
import '../support/temp_dir.dart';

class _Host extends FlowHost implements AddToNoteHost {
  _Host(super.context, super.workspace);

  @override
  void applyMagic(MagicRequest request) => linked.add(request.value);
  final linked = <String?>[];
  @override
  late final AudioFlow audio = AudioFlow(this);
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
      await Future.wait([...host.attachTasks.values]);
    });
  });

  testWidgets('a file is not linked into a vault opened meanwhile', (
    tester,
  ) async {
    final first = MemoryVault(), second = MemoryVault();
    final workspace = StillWorkspace(first);
    addTearDown(workspace.dispose);
    final host = _Host((await flowHost(tester, workspace)).context, workspace);
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('attach-');
      addTearDown(() => deleteTempDir(dir));
      final file = File('${dir.path}/manual.txt')..writeAsStringSync('boiler');
      final attached = AddToNoteFlow(host).attachFile(file);
      workspace.vault = Vault.withStorage(second);
      // Not null: what was shared would count as saved.
      await expectLater(attached, throwsStateError);
      expect(host.linked, isEmpty);
      expect(host.pendingAttach, isEmpty);
      expect([...first.files.keys, ...second.files.keys], isEmpty);
    });
  });

  testWidgets('a file is not linked into a page opened meanwhile', (
    tester,
  ) async {
    final vault = MemoryVault();
    final workspace = StillWorkspace(vault);
    addTearDown(workspace.dispose);
    final host = _Host((await flowHost(tester, workspace)).context, workspace);
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('attach-');
      addTearDown(() => deleteTempDir(dir));
      final file = File('${dir.path}/manual.txt')..writeAsStringSync('boiler');
      workspace.replaceNote('notes/boiler.typ', 'Boiler');
      final attached = AddToNoteFlow(host).attachFile(file);
      workspace.replaceNote('notes/garden.typ', 'Garden');
      await expectLater(attached, throwsStateError);
      expect(host.linked, isEmpty);
      expect(host.pendingAttach, isEmpty);
      expect(vault.files, isEmpty);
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
      await host.attachTasks[first];
      expect(await workspace.vault!.storage.readText(first!), 'boiler');
      expect(await flow.attachFile(file), first);
      expect(host.pendingAttach, isEmpty);
    });
  });

  for (final elsewhere in [true, false]) {
    testWidgets(
      'a file whose copy failed, attached again in '
      '${elsewhere ? 'another vault, is copied there' : 'the same vault, is copied'}',
      (tester) async {
        final first = MemoryVault()..full = true;
        final workspace = StillWorkspace(first);
        addTearDown(workspace.dispose);
        final host = _Host(
          (await flowHost(tester, workspace)).context,
          workspace,
        );
        await tester.runAsync(() async {
          final dir = await Directory.systemTemp.createTemp('attach-');
          addTearDown(() => deleteTempDir(dir));
          final file = File('${dir.path}/manual.txt')
            ..writeAsStringSync('boiler');
          final flow = AddToNoteFlow(host);
          final path = (await flow.attachFile(file))!;
          await host.attachTasks[path];
          expect(first.files, isEmpty);
          first.full = false;
          final second = MemoryVault();
          if (elsewhere) {
            workspace.vault = Vault.withStorage(second);
            workspace.entry = const VaultEntry(id: 'w', name: 'W', path: '');
          }
          final again = (await flow.attachFile(file))!;
          await host.attachTasks[again];
          final open = elsewhere ? second : first;
          expect(open.files.keys, [again]);
          expect(await open.readText(again), 'boiler');
          if (elsewhere) {
            expect(first.files, isEmpty, reason: 'it waits for its own vault');
            expect(host.pendingAttach.keys, [path]);
          } else {
            expect(again, path);
            expect(host.pendingAttach, isEmpty);
          }
        });
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
