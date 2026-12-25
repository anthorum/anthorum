import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/table/note_table_source.dart';

const _ptSource = '''#table(columns: 2,
  table.header([Навык], [Проверка]),
  [#strong[Грамматика]], [<20/26],
  [Фразы], [ok],
)''';

const _plainSource =
    'intro\n\n#table(columns: 2, [*Name*], [*Qty*], [apples], [3], [pears], [5])\n\nend';

AnthorumEditingController _controller(String source) =>
    AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );

String _tableId(AnthorumEditingController controller) => controller
    .document
    .blocks
    .firstWhere(
      (block) =>
          block.isProtected &&
          block.originalSource.trimLeft().startsWith('#table('),
    )
    .id;

void main() {
  test('PT lesson table loads with displayed cells', () async {
    final controller = _controller(_ptSource);
    addTearDown(controller.dispose);
    final table = await NoteTableSource(
      controller: controller,
      blockId: _tableId(controller),
      notePath: 'notes/x.typ',
    ).load();

    expect(table.columns.map((column) => column.name), ['Навык', 'Проверка']);
    expect(table.rows, [
      ['Грамматика', '<20/26'],
      ['Фразы', 'ok'],
    ]);
    expect(table.readOnly, isFalse);
    expect(table.notice, isNull);
  });

  test('plain note table stays editable', () async {
    final controller = _controller(_plainSource);
    addTearDown(controller.dispose);
    final table = await NoteTableSource(
      controller: controller,
      blockId: _tableId(controller),
      notePath: 'notes/x.typ',
    ).load();

    expect(table.readOnly, isFalse);
  });
}
