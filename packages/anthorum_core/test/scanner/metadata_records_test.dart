import 'dart:async';
import 'dart:io';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'support/inspectors.dart';

void main() {
    test('Format v1 and legacy records decode to the same values', () {
    final v1 = decodeAnthorumMetadataRecords(const [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {'schema': 1, 'entity': 'note', 'id': 'n1', 'title': 'Note'},
      ),
      TypstMetadataRecord(
        label: '<tylog-tag>',
        value: {'schema': 1, 'entity': 'tag', 'name': 'core'},
      ),
    ]);
    final legacy = decodeAnthorumMetadataRecords(const [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {'id': 'n1', 'title': 'Note'},
      ),
      TypstMetadataRecord(label: '<tylog-tag>', value: 'core'),
    ]);

    expect(v1.note?['id'], legacy.note?['id']);
    expect(v1.tags, legacy.tags);
  });

  test('records of the published anthorum package read like the vault ones', () {
    final decoded = decodeAnthorumMetadataRecords(const [
      TypstMetadataRecord(
        label: '<anthorum-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': 'n1',
          'title': 'Note',
          'kind': 'note',
        },
      ),
      TypstMetadataRecord(
        label: '<anthorum-link>',
        value: {'schema': 1, 'entity': 'link', 'target': 'n2'},
      ),
      TypstMetadataRecord(
        label: '<anthorum-task>',
        value: {'schema': 1, 'entity': 'task', 'id': 't1', 'text': ''},
      ),
    ]);

    expect(decoded.note?['id'], 'n1');
    expect(decoded.links, ['n2']);
    expect(decoded.tasks.single['id'], 't1');
    // Checked like any other record: a task without text is a problem.
    expect(
      decoded.problems.map((problem) => problem.code),
      contains('invalid-metadata-required-field'),
    );
  });

  test('fallback note preserves custom header properties', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_props_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText('notes/entity.typ', '''#show: tylog.note.with(
  id: "entity",
  title: "Entity",
  properties: ("email": "a@b.com", "rating": "4"),
)''');

    final index = await scanVaultStorage(storage);

    final note = index.notes.singleWhere(
      (note) => note.path == 'notes/entity.typ',
    );
    expect(note.properties['email'], 'a@b.com');
    expect(note.properties['rating'], '4');
  });

  test('failed inspection retains task custom properties', () async {
    final root = await Directory('.dart_tool').createTemp('task-properties-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")\n'
          '#tylog.task(id: "t", text: "Call", properties: (owner: "Ada", "estimate": 3, enabled: true,))',
    );
    final index = await scanVaultStorage(
      storage,
      inspector: FailingInspector(),
    );
    expect(index.tasks.single.properties, {
      'owner': 'Ada',
      'estimate': 3,
      'enabled': true,
    });
  });

  test('`properties: ()` is an empty list in Typst, and means none', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_empty_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A", properties: ())',
    );
    final index = await scanVaultStorage(
      storage,
      inspector: _EmptyPropertiesInspector(),
    );
    expect(index.notes.single.metadataSource, 'typst-query');
    expect(index.notes.single.properties, isEmpty);
    expect(index.problems, isEmpty);
  });

  test('a link to a calendar event note resolves', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_events_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'events/2026/11/e1.typ',
      '#show: tylog.note.with(id: "e1", title: "Class", kind: "event")',
    );
    await storage.writeText(
      'daily/2026/11/2026-11-30.typ',
      '#show: tylog.note.with(id: "2026-11-30", title: "Day")\n'
          '#tylog.ref-note("e1")[Class]',
    );
    final index = await scanVaultStorage(storage, inspector: SourceInspector());
    expect(index.problems.where((p) => p.code == 'broken-link'), isEmpty);
  });

  test('inspection files exclude other note sources', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_files_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")',
    );
    await storage.writeText(
      'articles/big.typ',
      '#show: tylog.note.with(id: "big", title: "Big")',
    );
    await storage.writeText('_system/tylog.typ', '// helper');
    await storage.writeBytes('files/photo.jpg', [1, 2, 3]);
    final inspector = _FileCapturingInspector();

    await scanVaultStorage(storage, inspector: inspector);

    expect(inspector.fileKeys, contains('_system/tylog.typ'));
    expect(inspector.fileKeys, contains('files/photo.jpg'));
    expect(inspector.fileKeys, isNot(contains('notes/a.typ')));
    expect(inspector.fileKeys, isNot(contains('articles/big.typ')));
  });

  test('local storage rejects traversal', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_paths_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);

    expect(() => storage.writeText('../outside', 'no'), throwsArgumentError);
    expect(await File('${root.parent.path}/outside').exists(), isFalse);
  });

  group('stripLogseqNoise', () {
    // A CLOCK: record is the user's time tracking. This runs from a one-tap
    // Settings action and saveNote makes it permanent, so a drawer holding any
    // is left completely alone rather than risk an unrecoverable delete.
    test('a drawer holding time records is preserved untouched', () {
      const source =
          '= Day\n'
          '\n'
          '- #tylog.task(id: "t1", text: "Ship it", status: "done")\n'
          ':LOGBOOK:\n'
          'CLOCK: [2025-12-25 Thu 12:33:43]--[2025-12-27 Sat 09:15:31]\n'
          ':END:\n'
          '- Real content\n'
          '-\n';

      final stripped = stripLogseqNoise(source);

      expect(stripped, contains('CLOCK:'));
      expect(stripped, contains(':LOGBOOK:'));
      expect(stripped, contains('Real content'));
      // The trailing empty block is still cleaned.
      expect(stripped.trimRight(), endsWith('- Real content'));
    });

    test('an empty drawer with no time records is still cleaned', () {
      const source =
          '- one\n'
          ':LOGBOOK:\n'
          '- State "DONE" from "LATER" [2023-10-01 Sun]\n'
          ':END:\n'
          '- two\n';

      final stripped = stripLogseqNoise(source);

      expect(stripped, isNot(contains('LOGBOOK')));
      expect(stripped, isNot(contains('State "DONE"')));
      expect(stripped, contains('one'));
      expect(stripped, contains('two'));
    });

    test('an interior empty bullet is deliberate spacing and stays', () {
      const source = '- one\n-\n- two\n';
      expect(stripLogseqNoise(source), source);
    });

    test('unbalanced drawers never swallow content', () {
      const source = '- before\n:END:\n- middle\n:LOGBOOK:\n- after\n';

      final stripped = stripLogseqNoise(source);

      expect(stripped, contains('before'));
      expect(stripped, contains('middle'));
      expect(stripped, contains('after'));
      expect(stripped, isNot(contains(':END:')));
    });

    test('is idempotent, and identical when there is nothing to strip', () {
      const clean = '= Note\n\n- one\n- two\n';
      expect(stripLogseqNoise(clean), same(clean));

      const dirty = '- a\n:LOGBOOK:\n:END:\n- b\n';
      final once = stripLogseqNoise(dirty);
      expect(stripLogseqNoise(once), same(once));
    });
  });
}

class _EmptyPropertiesInspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async =>
      const [
        TypstMetadataRecord(
          label: '<tylog-note>',
          value: {
            'schema': 1,
            'entity': 'note',
            'id': 'a',
            'title': 'A',
            'kind': 'note',
            'properties': <Object?>[],
          },
        ),
      ];
}

class _FileCapturingInspector implements TypstInspector {
  final fileKeys = <String>{};
  final _delegate = SourceInspector();

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) {
    fileKeys.addAll(input.files.keys);
    return _delegate.inspect(input);
  }
}
