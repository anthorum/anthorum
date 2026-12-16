import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/relation_picker.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(
  String id,
  String title,
  String kind, {
  List<String> partOf = const [],
}) => NoteRef(
  id: id,
  path: '$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
  partOf: partOf,
);

final _candidates = [
  _note('quill', 'Quill Guild', 'organization'),
  _note('studio', 'Quill Guild Studio', 'organization', partOf: ['quill']),
  _note('lab', 'Lab', 'organization', partOf: ['quill guild', 'ghost']),
  _note('solo', 'Solo', 'organization'),
  _note('multi', 'Multi', 'organization', partOf: ['harbor', 'quill']),
];
final _all = [..._candidates, _note('harbor', 'Harbor Group', 'place')];
final _ontology = Ontology(const [
  {
    'classes': {
      'organization': {'label': 'Organization'},
      'company': {'is_a': 'organization'},
      'person': {'label': 'Person'},
    },
  },
]);
const _column = TableColumn(
  'organization',
  ColumnType.entity,
  label: 'Organization',
  range: 'organization',
);

Future<void> _openPicker(
  WidgetTester tester, {
  List<NoteRef>? candidates,
  Iterable<NoteRef>? allNotes,
  bool popover = false,
  bool useFactory = false,
}) async {
  tester.view.physicalSize = popover
      ? const Size(1200, 800)
      : const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(Brightness.light),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              if (useFactory) {
                relationPickerFor(
                  notes: () => _all,
                  ontology: _ontology,
                  createNote: (_, _) async => null,
                )(context, _column, '');
              } else {
                final anchor = popover
                    ? const Rect.fromLTWH(100, 100, 48, 48)
                    : null;
                if (allNotes == null) {
                  pickRelation(
                    context,
                    column: _column,
                    candidates: candidates ?? _candidates,
                    create: (_) async => null,
                    anchor: anchor,
                  );
                } else {
                  pickRelation(
                    context,
                    column: _column,
                    candidates: candidates ?? _candidates,
                    allNotes: allNotes,
                    create: (_) async => null,
                    anchor: anchor,
                  );
                }
              }
            },
            child: const Text('Open picker'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open picker'));
  await tester.pumpAndSettle();
}

Future<void> _expectRow(
  WidgetTester tester,
  String title,
  String subtitle,
) async {
  await tester.enterText(find.byType(TextField), title);
  await tester.pumpAndSettle();
  final row = find.ancestor(
    of: find.text(title),
    matching: find.byType(ListTile),
  );
  expect(row, findsOneWidget);
  expect(
    find.descendant(of: row, matching: find.text(subtitle)),
    findsOneWidget,
  );
}

Future<void> _expectAllRows(WidgetTester tester) async {
  await _expectRow(tester, 'Quill Guild', 'Organization');
  await _expectRow(
    tester,
    'Quill Guild Studio',
    'Organization · part of Quill Guild',
  );
  await _expectRow(tester, 'Lab', 'Organization · part of Quill Guild');
  await _expectRow(tester, 'Solo', 'Organization');
  await _expectRow(
    tester,
    'Multi',
    'Organization · part of Harbor Group, Quill Guild',
  );
}

void main() {
  testWidgets('sheet shows resolved parents in each row', (tester) async {
    await _openPicker(tester, allNotes: _all);
    await _expectAllRows(tester);
  });

  testWidgets('popover shows resolved parents in each row', (tester) async {
    await _openPicker(tester, allNotes: _all, popover: true);
    expect(find.byKey(const ValueKey('note-picker-popover')), findsOneWidget);
    await _expectAllRows(tester);
  });

  testWidgets('default allNotes resolves parents among candidates', (
    tester,
  ) async {
    await _openPicker(tester);
    await _expectRow(tester, 'Multi', 'Organization · part of Quill Guild');
  });

  testWidgets('empty kind has no leading separator', (tester) async {
    await _openPicker(
      tester,
      candidates: [
        ..._candidates,
        _note('untyped', 'Untyped', '', partOf: ['quill']),
      ],
      allNotes: _all,
    );
    await _expectRow(tester, 'Untyped', 'part of Quill Guild');
  });

  testWidgets('create row keeps its subtitle', (tester) async {
    await _openPicker(tester, allNotes: _all);
    await tester.enterText(find.byType(TextField), 'New company');
    await tester.pumpAndSettle();
    final row = find.ancestor(
      of: find.text("Create 'New company'"),
      matching: find.byType(ListTile),
    );
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('New organization')),
      findsOneWidget,
    );
  });

  testWidgets('factory supplies all notes for parent resolution', (
    tester,
  ) async {
    await _openPicker(tester, useFactory: true);
    await _expectAllRows(tester);
  });
}
