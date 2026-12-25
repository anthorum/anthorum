import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum_core/table.dart';

import '../w48/typst_compile.dart';

const s1 = '''#table(
  columns: 2,
  table.header([*Name*], [*Qty*]),
  [apples], [#strong[3]],
  [pears], [5],
  table.footer([Total], [8]),
)''';

const _merged =
    '#table(columns: 2, [A], [B], table.cell(rowspan: 2)[r], [p], [q])';

AnthorumEditingController _controller(String text) => AnthorumEditingController(
  source: text,
  onSourceChanged: (_) {},
  onError: (_) {},
  onProtectedTap: (_) {},
);

String _tableId(AnthorumEditingController controller) => controller
    .document
    .blocks
    .firstWhere(
      (block) => block.isProtected && block.originalSource.contains('#table('),
    )
    .id;

Future<(AnthorumEditingController, NoteTableSource, String)> _load(
  String text, {
  String path = 'notes/x.typ',
}) async {
  final controller = _controller(text);
  final id = _tableId(controller);
  final source = NoteTableSource(
    controller: controller,
    blockId: id,
    notePath: path,
  );
  await source.load();
  return (controller, source, id);
}

void main() {
  test('an ordinary cell edit patches only that cell', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['pears', '6'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(controller.protectedSource(id), s1.replaceFirst('[5]', '[6]'));
  });

  test('an unchanged rich cell keeps its source', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          edited: {
            0: ['apples2', '3'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      controller.protectedSource(id),
      s1.replaceFirst('[apples]', '[apples2]'),
    );
  });

  test('an edited rich cell is written as typed', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          edited: {
            0: ['apples', '#strong[4]'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      controller.protectedSource(id),
      s1.replaceFirst('[#strong[3]]', '[#strong[4]]'),
    );
  });

  test('refuses malformed typed text and reports why', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          edited: {
            0: ['apples', '#strong[4'],
          },
        ),
      ),
      SaveResult.failed,
    );
    expect(
      (source as RefusingTableSource).lastRefusal,
      'The text has an unclosed bracket, parenthesis, brace or quote.',
    );
    expect(controller.protectedSource(id), s1);
  });

  test('adds a row before the footer', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          added: [
            ['figs', '2'],
          ],
        ),
      ),
      SaveResult.saved,
    );
    expect(
      controller.protectedSource(id),
      s1.replaceFirst('  table.footer', '  [figs], [2],\n  table.footer'),
    );
  });

  test('deletes an ordinary row and a footer row', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(const TableChanges(deleted: {1})),
      SaveResult.saved,
    );
    expect(
      controller.protectedSource(id),
      s1.replaceFirst('  [pears], [5],\n', ''),
    );

    final (footerController, footerSource, footerId) = await _load(s1);
    addTearDown(footerController.dispose);
    expect(
      await footerSource.save(const TableChanges(deleted: {2})),
      SaveResult.saved,
    );
    expect(
      footerController.protectedSource(footerId),
      s1.replaceFirst('  table.footer([Total], [8]),\n', ''),
    );
  });

  test('renames a header while preserving its emphasis', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          header: ['Item', 'Qty'],
          allRows: [
            ['apples', '3'],
            ['pears', '5'],
            ['Total', '8'],
          ],
        ),
      ),
      SaveResult.saved,
    );
    expect(
      controller.protectedSource(id),
      s1.replaceFirst('[*Name*]', '[*Item*]'),
    );
  });

  test('adds a column while preserving existing cell source', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    const expected = '''#table(
  columns: 3,
  table.header([*Name*], [*Qty*], [*Note*]),
  [apples], [#strong[3]], [],
  [pears], [5], [],
  table.footer([Total], [8], []),
)''';
    expect(
      await source.save(
        const TableChanges(
          header: ['Name', 'Qty', 'Note'],
          allRows: [
            ['apples', '3', ''],
            ['pears', '5', ''],
            ['Total', '8', ''],
          ],
          addedColumn: 2,
        ),
      ),
      SaveResult.saved,
    );
    expect(controller.protectedSource(id), expected);
  });

  test('deletes a column while preserving remaining cell source', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    const expected = '''#table(
  columns: 1,
  table.header([*Name*]),
  [apples],
  [pears],
  table.footer([Total]),
)''';
    expect(
      await source.save(
        const TableChanges(
          header: ['Name'],
          allRows: [
            ['apples'],
            ['pears'],
            ['Total'],
          ],
          deletedColumn: 1,
        ),
      ),
      SaveResult.saved,
    );
    expect(controller.protectedSource(id), expected);
  });

  test('edits a covered rowspan cell once, even through two slots', () async {
    final (controller, source, id) = await _load(_merged);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['r2', 'q'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(controller.protectedSource(id), _merged.replaceFirst('[r]', '[r2]'));

    final (bothController, bothSource, bothId) = await _load(_merged);
    addTearDown(bothController.dispose);
    expect(
      await bothSource.save(
        const TableChanges(
          edited: {
            0: ['x', 'p'],
            1: ['y', 'q'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      bothController.protectedSource(bothId),
      _merged.replaceFirst('[r]', '[x]'),
    );
  });

  test('refuses deleting a row that holds a merged cell', () async {
    final (controller, source, id) = await _load(_merged);
    addTearDown(controller.dispose);
    expect(
      await source.save(const TableChanges(deleted: {0})),
      SaveResult.failed,
    );
    expect(
      (source as RefusingTableSource).lastRefusal,
      "This row holds a merged cell: edit the table's source to delete it.",
    );
    expect(controller.protectedSource(id), _merged);
  });

  test('checks source changes, locked paths, and load refusal', () async {
    final (changedController, changedSource, changedId) = await _load(s1);
    addTearDown(changedController.dispose);
    changedController.replaceProtected(changedId, '#table(columns: 1, [x])');
    expect(
      await changedSource.save(
        const TableChanges(
          edited: {
            0: ['x', '3'],
          },
        ),
      ),
      SaveResult.changedOnDisk,
    );

    for (final path in ['articles/x.typ', 'screenshots/x.typ']) {
      final (controller, source, _) = await _load(s1, path: path);
      addTearDown(controller.dispose);
      expect(
        await source.save(
          const TableChanges(
            edited: {
              0: ['x', '3'],
            },
          ),
        ),
        SaveResult.readOnly,
      );
    }

    final (refusedController, refusedSource, _) = await _load(
      '#table(columns: 2, ..rows)',
    );
    addTearDown(refusedController.dispose);
    expect(
      await refusedSource.save(
        const TableChanges(
          edited: {
            0: ['x', '3'],
          },
        ),
      ),
      SaveResult.readOnly,
    );
  });

  test('reloads its model for consecutive saves', () async {
    final (controller, source, id) = await _load(s1);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['pears', '6'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      await source.save(
        const TableChanges(
          edited: {
            0: ['apples2', '3'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      controller.protectedSource(id),
      s1.replaceFirst('[5]', '[6]').replaceFirst('[apples]', '[apples2]'),
    );
  });

  testWidgets('every saved note compiles', (tester) async {
    final saved = <String>[];
    await tester.runAsync(() async {
      for (final (text, changes) in [
        (
          s1,
          const TableChanges(
            edited: {
              0: ['apples', '#strong[4]'],
            },
          ),
        ),
        (
          s1,
          const TableChanges(
            added: [
              ['figs', '2'],
            ],
          ),
        ),
        (s1, const TableChanges(deleted: {1})),
        (s1, const TableChanges(deleted: {2})),
        (
          s1,
          const TableChanges(
            header: ['Name', 'Qty', 'Note'],
            allRows: [
              ['apples', '3', ''],
              ['pears', '5', ''],
              ['Total', '8', ''],
            ],
            addedColumn: 2,
          ),
        ),
        (
          s1,
          const TableChanges(
            header: ['Name'],
            allRows: [
              ['apples'],
              ['pears'],
              ['Total'],
            ],
            deletedColumn: 1,
          ),
        ),
        (
          s1,
          const TableChanges(
            edited: {
              1: ['pears', '6'],
            },
          ),
        ),
        (
          _merged,
          const TableChanges(
            edited: {
              1: ['r2', 'q'],
            },
          ),
        ),
      ]) {
        final (controller, source, id) = await _load(text);
        expect(await source.save(changes), SaveResult.saved);
        saved.add(controller.protectedSource(id));
        controller.dispose();
      }
    });
    for (final text in saved) {
      await expectTypstCompiles(tester, text);
    }
  });
}
