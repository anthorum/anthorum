import 'package:anthorum/widgets/ds/record_card.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

({TableColumn column, String value}) _f(
  String name,
  String value, [
  ColumnType type = ColumnType.text,
]) => (column: TableColumn(name, type), value: value);

void main() {
  test('the second line is the first two filled fields, without names', () {
    expect(
      recordLine([
        _f('Phone', ''),
        _f('Organization', '[[o1|Northwind Labs]]', ColumnType.entity),
        _f('Newsletter', 'false', ColumnType.checkbox),
        _f('Skills', 'Dart, Typst', ColumnType.multiSelect),
        _f('Role', 'Engineer'),
      ]),
      'Northwind Labs · Dart, Typst',
    );
    expect(recordLine([_f('Phone', ' ')]), '');
    expect(
      recordLine([_f('Newsletter', 'Yes', ColumnType.checkbox)]),
      'Newsletter',
    );
  });

  test('initials skip titles', () {
    expect(RecordAvatar.initials('Dr. Alexandra Berg-Lind'), 'AB');
    expect(RecordAvatar.initials('mara'), 'M');
    expect(RecordAvatar.initials(''), '');
  });

  testWidgets('a selected and a locked row show it', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RecordRow(
                key: Key('row'),
                title: 'Mara',
                line: 'Engineer',
                leading: RecordAvatar(icon: Icons.person, name: 'Mara'),
                selected: true,
                locked: true,
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    expect(find.byIcon(Icons.lock), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('row'))).height, 60);
  });
}
