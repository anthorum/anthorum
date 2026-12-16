import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';

/// Battery mode on phones (LSP.16b): a syntax-only scan compiles nothing,
/// parses changed notes from source as 'deferred' without a problem, and the
/// next scan with an inspector re-queries them.
class _CountingInspector implements TypstInspector {
  int calls = 0;
  String title = 'Queried title';

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    calls++;
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': 'a',
          'title': title,
          'kind': 'note',
          'properties': <String, Object?>{},
        },
      ),
    ];
  }
}

void main() {
  test('syntax-only scans defer compiles until the next full scan', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_syntax_only_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#import "/_system/tylog.typ" as tylog\n\n= Original\n',
    );
    final inspector = _CountingInspector();
    final first = await scanVaultStorage(storage, inspector: inspector);
    expect(inspector.calls, 1);
    expect(first.notesByPath['notes/a.typ']!.metadataSource, 'typst-query');

    // An edit in battery mode: no compile, a source parse, no problem.
    await storage.writeText(
      'notes/a.typ',
      '#import "/_system/tylog.typ" as tylog\n\n= Edited on the train\n',
    );
    final saving = await scanVaultStorage(
      storage,
      inspector: inspector,
      previous: first,
      stale: {'notes/a.typ'},
      syntaxOnly: true,
    );
    expect(inspector.calls, 1, reason: 'battery mode compiles nothing');
    final deferred = saving.notesByPath['notes/a.typ']!;
    expect(deferred.metadataSource, 'deferred');
    expect(
      saving.problems.where((p) => p.code == 'metadata-fallback'),
      isEmpty,
      reason: 'a deferred compile is not a broken note',
    );

    // Still in battery mode, unchanged: reused, still no problem, no compile.
    final again = await scanVaultStorage(
      storage,
      inspector: inspector,
      previous: saving,
      syntaxOnly: true,
    );
    expect(inspector.calls, 1);
    expect(again.notesByPath['notes/a.typ']!.metadataSource, 'deferred');
    expect(again.problems.where((p) => p.code == 'metadata-fallback'), isEmpty);

    // Battery mode ends: the next scan upgrades the deferred note.
    inspector.title = 'Edited on the train';
    final full = await scanVaultStorage(
      storage,
      inspector: inspector,
      previous: again,
    );
    expect(inspector.calls, 2);
    final upgraded = full.notesByPath['notes/a.typ']!;
    expect(upgraded.metadataSource, 'typst-query');
    expect(upgraded.title, 'Edited on the train');
  });
}
