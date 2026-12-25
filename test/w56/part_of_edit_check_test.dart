import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/entity_table_source.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../w48/typst_compile.dart';

String _note(
  String id,
  String title,
  String kind, {
  Map<String, Object?> properties = const {},
  String? project,
}) {
  var text = replaceNoteHeader(
    '',
    NoteMetadataDraft(id: id, title: title, kind: kind, properties: properties),
  );
  if (project != null) {
    text = replaceNoteFields(text, {'project': '"$project"'});
  }
  return '$text\nA body that must stay unchanged.\n';
}

String _withoutPropertiesLine(String text) => text
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('properties:'))
    .join('\n');

void main() {
  testWidgets('Part of is edited end to end through the picker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final files = <String, String>{
      'notes/project.typ': _note('proj-1', 'Thesis project', 'project'),
      'notes/lab.typ': _note('lab-1', 'Lab', 'project'),
      'notes/ana.typ': _note(
        'ana',
        'Ana',
        'person',
        properties: {
          'part_of': ['proj-1'],
          'email': 'ana@x.pt',
        },
      ),
      'notes/cy.typ': _note('cy', 'Cy', 'person', project: 'lab-1'),
      'notes/di.typ': _note('di', 'Di', 'person'),
    };
    final source = EntityTableSource(
      kind: 'person',
      notes: () => [
        for (final entry in files.entries) scanNote(entry.key, entry.value),
      ],
      mutateNote: (path, mutate) async {
        files[path] = mutate(files[path]!);
        return true;
      },
      createEntity: (name, fields) async => null,
    );
    final controller = DatabaseController(source);
    await controller.load();
    final data = controller.data!;
    final partOf = data.columns.indexWhere(
      (column) => column.name == 'part_of',
    );
    int row(String name) =>
        data.rows.indexWhere((values) => values.first == name);
    Finder cell(String name, int column) =>
        find.byKey(Key('grid-cell-${row(name)}-$column'));
    Finder inCell(String name, Finder matching) =>
        find.descendant(of: cell(name, partOf), matching: matching);
    final panel = find.byKey(const Key('record-side-panel'));
    var pickerCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'People',
            icon: Icons.people,
            initialLayout: ViewLayout.table,
            onNew: () {},
            pickRelation:
                (
                  context,
                  column,
                  value, {
                  anchor,
                  rowPath,
                  allowCreate = true,
                }) async {
                  pickerCalls++;
                  return scanNote('notes/lab.typ', files['notes/lab.typ']!);
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      inCell('Ana', find.text('Thesis project')),
      findsOneWidget,
      reason: 'Rule 1',
    );
    expect(inCell('Cy', find.text('Lab')), findsOneWidget, reason: 'Rule 1');
    for (final name in ['Ana', 'Cy', 'Di']) {
      for (final id in ['proj-1', 'lab-1']) {
        expect(
          inCell(
            name,
            find.byWidgetPredicate(
              (widget) =>
                  widget is Text && (widget.data?.contains(id) ?? false),
            ),
          ),
          findsNothing,
          reason: 'Rule 1',
        );
      }
    }

    final diBefore = files['notes/di.typ']!;
    await tester.tap(cell('Di', partOf), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(pickerCalls, 1, reason: 'Rule 2');
    final diAfter = files['notes/di.typ']!;
    expect(scanNote('notes/di.typ', diAfter).properties['part_of'], [
      '[[lab-1|Lab]]',
    ], reason: 'Rule 2');
    expect(
      _withoutPropertiesLine(diAfter),
      _withoutPropertiesLine(diBefore),
      reason: 'Rule 2',
    );
    await expectTypstCompiles(tester, diAfter);
    expect(inCell('Di', find.text('Lab')), findsOneWidget, reason: 'Rule 2');

    await tester.tap(cell('Cy', 0));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: panel, matching: find.text('Lab')),
      findsOneWidget,
      reason: 'Rule 3',
    );
    expect(
      find.descendant(
        of: panel,
        matching: find.byKey(const Key('link-remove-lab-1')),
      ),
      findsNothing,
      reason: 'Rule 3',
    );
    expect(
      find.descendant(
        of: panel,
        matching: find.byKey(const Key('link-add-part_of')),
      ),
      findsOneWidget,
      reason: 'Rule 3',
    );

    await tester.tap(cell('Ana', 0));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: panel, matching: find.text('Thesis project')),
      findsOneWidget,
      reason: 'Rule 4',
    );
    final remove = find.descendant(
      of: panel,
      matching: find.byKey(const Key('link-remove-proj-1')),
    );
    expect(remove, findsOneWidget, reason: 'Rule 4');
    final anaBefore = files['notes/ana.typ']!;
    await tester.tap(remove);
    await tester.pumpAndSettle();
    final anaAfter = files['notes/ana.typ']!;
    expect(
      scanNote('notes/ana.typ', anaAfter).properties.containsKey('part_of'),
      isFalse,
      reason: 'Rule 4',
    );
    expect(
      _withoutPropertiesLine(anaAfter),
      _withoutPropertiesLine(anaBefore),
      reason: 'Rule 4',
    );
    await expectTypstCompiles(tester, anaAfter);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
      scanNote('notes/ana.typ', files['notes/ana.typ']!).properties['part_of'],
      ['[[proj-1|Thesis project]]'],
      reason: 'Rule 5',
    );
    expect(
      _withoutPropertiesLine(files['notes/ana.typ']!),
      _withoutPropertiesLine(anaBefore),
      reason: 'Rule 5',
    );
    await expectTypstCompiles(tester, files['notes/ana.typ']!);
  });
}
