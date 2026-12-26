import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';

import '../support/temp_dir.dart';

/// Holds every inspect while [gate] is set, so a scan can be caught mid-run.
class _GatedInspector implements TypstInspector {
  Completer<void>? gate;
  final entered = StreamController<String>.broadcast();

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    entered.add(input.path);
    final g = gate;
    if (g != null) await g.future;
    final note = scanNote(input.path, input.source);
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': note.id,
          'title': note.title,
          'kind': note.kind,
          'tags': note.tags,
          'aliases': note.aliases,
          'properties': note.properties,
        },
      ),
    ];
  }
}

String _note(String id, String title) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "$id", title: "$title")\n\nBody\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a write made while a refresh runs reaches the index (W66.G1 kanban '
      'second drag)', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_inflight_');
    addTearDown(() => deleteTempDir(root));
    final inspector = _GatedInspector();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: inspector,
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'v', name: 'V', path: root.path),
      storage: LocalVaultStorage(root),
    );
    for (final id in ['a', 'b']) {
      final f = File('${root.path}/notes/$id.typ');
      await f.parent.create(recursive: true);
      await f.writeAsString(_note(id, 'old $id'));
      await f.setLastModified(DateTime.utc(2026, 12, 1));
    }
    await controller.refreshIndex(always: true);
    expect(controller.index!.notesByPath.keys, contains('notes/b.typ'));

    inspector.gate = Completer<void>();
    final firstInspect = inspector.entered.stream.first;
    expect(
      await controller.mutateNote('notes/a.typ', (_) => _note('a', 'new a')),
      isTrue,
    );
    await firstInspect; // refresh 1 is now mid-scan
    expect(
      await controller.mutateNote('notes/b.typ', (_) => _note('b', 'new b')),
      isTrue,
    );
    inspector.gate!.complete();
    inspector.gate = null;
    await controller.waitForMutationRefresh();
    expect(controller.index!.notesByPath['notes/a.typ']!.title, 'new a');
    expect(controller.index!.notesByPath['notes/b.typ']!.title, 'new b');
  });
}
