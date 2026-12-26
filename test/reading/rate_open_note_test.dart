// W62.F1: rating the article open in reading mode (the A24 case, 2026-12-04)
// must write the rating to the file and to the index entry `canRate` reads.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';

import '../support/temp_dir.dart';

const _path = 'articles/zz-sync-test-20261204.typ';
// Byte-for-byte the header the real app had (no trailing newline).
const _source = '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "zz-sync-test-20261204",
  title: "ZZ TyLog sync test 2026-12-04",
  kind: "article",
  date: "2026-12-04",
  tags: (),
  aliases: (),
  project: none,
  properties: ("status": "unread", "source": "test",),
)

= ZZ TyLog sync test 2026-12-04

Throwaway article for the 0.33.0 delete-sync check. Safe to delete.''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rating the open article writes the file and the index', () async {
    final root = await Directory.systemTemp.createTemp('w62_rate_');
    addTearDown(() => deleteTempDir(root));

    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'v', name: 'v', path: root.path),
      storage: LocalVaultStorage(root),
    );
    for (var i = 0; i < 200 && controller.index == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await controller.vault!.saveNote(_path, _source);
    await controller.refreshIndex(always: true);
    expect(controller.index!.notesByPath[_path]?.kind, 'article');

    // Reading mode keeps the article as the open note.
    controller.replaceNote(_path, _source);
    final ok = await controller.mutateNote(
      _path,
      (s) => replaceNoteProperty(s, 'rating', '1'),
    );
    expect(ok, isTrue);

    final written = await File('${root.path}/$_path').readAsString();
    expect(written, contains('"rating": "1"'));
    for (var i = 0; i < 100; i++) {
      if (controller.index!.notesByPath[_path]?.properties['rating'] != null) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(controller.index!.notesByPath[_path]!.properties['rating'], '1');
  });
}

class _ScanInspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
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
          'date': note.date,
          'tags': note.tags,
          'aliases': note.aliases,
          'properties': note.properties,
        },
      ),
    ];
  }
}
