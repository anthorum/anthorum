// W55.T76: a note-table save must not rewrite cells the user did not touch.
// Found on the A24: `[Two boxes, *urgent*]` became `[Two boxes, \*urgent\*]`
// after an edit in another row.
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum_core/table.dart';

import '../w48/typst_compile.dart';

const _table = r'''#table(
  columns: 3,
  [*Item*], [*Owner*], [*Notes*],
  [Loan], [Marta], [Promised _back_ by Friday],
  [Scans], [Rui], [Pages 1 to 40 done],
  [Paper], [Ines], [Two boxes, *urgent*],
  [Price], [Otto], [costs 5 \* 2, see #link("https://example.org")[site]],
)''';

Future<(AnthorumEditingController, NoteTableSource, String)> _load(
  String text,
) async {
  final controller = AnthorumEditingController(
    source: text,
    onSourceChanged: (_) {},
    onError: (_) {},
    onProtectedTap: (_) {},
  );
  final id = controller.document.blocks
      .firstWhere(
        (block) =>
            block.isProtected &&
            block.originalSource.trimLeft().startsWith('#table('),
      )
      .id;
  final source = NoteTableSource(
    controller: controller,
    blockId: id,
    notePath: 'notes/table.typ',
  );
  await source.load();
  return (controller, source, id);
}

const _plain = r'''#table(
  columns: 3,
  [*Item*], [*Owner*], [*Notes*],
  [Loan], [Marta], [Promised _back_ by Friday],
  [Scans], [Rui], [Pages 1 to 40 done],
  [Paper], [Ines], [Two boxes, *urgent*],
)''';

void main() {
  test('an edit in one row leaves every other cell as written', () async {
    final (controller, source, id) = await _load(_plain);
    addTearDown(controller.dispose);

    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['Scans', 'Rui X', 'Pages 1 to 40 done'],
          },
        ),
      ),
      SaveResult.saved,
    );

    expect(
      controller.protectedSource(id),
      _plain.replaceFirst('[Rui]', '[Rui X]'),
    );
  });

  // W58.18: a cell that holds markup is a rich cell; its edit is Typst text
  // written as typed (user: "Edit as Typst text").
  test(
    'a rich cell is written as typed, its row neighbours are kept',
    () async {
      final (controller, source, id) = await _load(_plain);
      addTearDown(controller.dispose);

      await source.save(
        const TableChanges(
          edited: {
            2: ['Paper', 'Ines', 'Three boxes, *urgent*'],
          },
        ),
      );

      final saved = controller.protectedSource(id);
      expect(saved, contains('[Three boxes, *urgent*]'));
      expect(saved, contains('[Promised _back_ by Friday]'));
      expect(saved, contains('[*Item*], [*Owner*], [*Notes*]'));
    },
  );

  test('a second save still keeps the untouched markup', () async {
    final (controller, source, id) = await _load(_plain);
    addTearDown(controller.dispose);

    await source.save(
      const TableChanges(
        edited: {
          1: ['Scans', 'Rui X', 'Pages 1 to 40 done'],
        },
      ),
    );
    await source.save(
      const TableChanges(
        edited: {
          0: ['Loan', 'Marta Y', 'Promised _back_ by Friday'],
        },
      ),
    );

    final saved = controller.protectedSource(id);
    expect(saved, contains('[Marta Y]'));
    expect(saved, contains('[Promised _back_ by Friday]'));
    expect(saved, contains('[Two boxes, *urgent*]'));
  });

  test('added and deleted rows leave the other rows as written', () async {
    final (controller, source, id) = await _load(_plain);
    addTearDown(controller.dispose);

    await source.save(
      const TableChanges(
        deleted: {1},
        added: [
          ['Ink', 'Hugo', 'black'],
        ],
      ),
    );

    final saved = controller.protectedSource(id);
    expect(saved, isNot(contains('Scans')));
    expect(saved, contains('[Ink], [Hugo], [black]'));
    expect(saved, contains('[Loan], [Marta], [Promised _back_ by Friday]'));
    expect(saved, contains('[Paper], [Ines], [Two boxes, *urgent*]'));
  });

  test('adding and deleting a column keeps the cells of the others', () async {
    final (controller, source, id) = await _load(_plain);
    addTearDown(controller.dispose);

    await source.save(
      const TableChanges(
        header: ['Item', 'Owner', 'Notes', 'Due'],
        allRows: [
          ['Loan', 'Marta', 'Promised _back_ by Friday', ''],
          ['Scans', 'Rui', 'Pages 1 to 40 done', ''],
          ['Paper', 'Ines', 'Two boxes, *urgent*', ''],
        ],
      ),
    );
    var saved = controller.protectedSource(id);
    expect(saved, contains('[Promised _back_ by Friday], []'));
    expect(saved, contains('[Two boxes, *urgent*], []'));

    await source.save(
      const TableChanges(
        header: ['Item', 'Notes', 'Due'],
        allRows: [
          ['Loan', 'Promised _back_ by Friday', ''],
          ['Scans', 'Pages 1 to 40 done', ''],
          ['Paper', 'Two boxes, *urgent*', ''],
        ],
      ),
    );
    saved = controller.protectedSource(id);
    expect(saved, contains('[Loan], [Promised _back_ by Friday], []'));
    expect(saved, contains('[Paper], [Two boxes, *urgent*], []'));
    expect(saved, isNot(contains('Marta')));
  });

  testWidgets('the saved table compiles and keeps its bold', (tester) async {
    late String saved;
    await tester.runAsync(() async {
      final (controller, source, id) = await _load(_plain);
      await source.save(
        const TableChanges(
          edited: {
            1: ['Scans', 'Rui X', 'Pages 1 to 40 done'],
          },
        ),
      );
      saved = controller.protectedSource(id);
      controller.dispose();
    });
    expect(saved, contains('*urgent*'));
    expect(saved, isNot(contains(r'\*')));
    await expectTypstCompiles(tester, saved);
  });

  test('a table with code in a cell is editable and keeps that code', () async {
    final (controller, source, _) = await _load(_table);
    addTearDown(controller.dispose);
    expect(
      await source.save(
        const TableChanges(
          edited: {
            0: ['Loan', 'Marta', 'Back'],
          },
        ),
      ),
      SaveResult.saved,
    );
    final id = controller.document.blocks
        .firstWhere(
          (block) =>
              block.isProtected &&
              block.originalSource.trimLeft().startsWith('#table('),
        )
        .id;
    final saved = controller.protectedSource(id);
    expect(saved, contains('[Back]'));
    expect(saved, contains('#link("https://example.org")[site]'));
    expect(saved, contains(r'costs 5 \* 2'));
  });
}
