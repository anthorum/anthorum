import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/relation_picker.dart';
import 'package:anthorum/table/record_peek.dart' show PickRelation;
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum/widgets/note_picker_sheet.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

final _ontology = Ontology(const [
  {
    'classes': {
      'organization': {'label': 'Organization'},
      'company': {'is_a': 'organization'},
      'person': {'label': 'Person'},
      'place': {'label': 'Place'},
      'booking': {'label': 'Booking'},
    },
  },
]);

NoteRef _note(String id, String title, String kind) => NoteRef(
  id: id,
  path: '$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
);

final _notes = [
  _note('org1', 'Acme', 'organization'),
  _note('company1', 'Northwind', 'company'),
  _note('person1', 'Ada', 'person'),
  _note('note1', 'A note', 'note'),
  _note('daily1', 'A day', 'daily'),
];

final _externalNotes = [
  NoteRef(
    id: 'olt-activity-3',
    path: 'olt:activities/3',
    title: 'Workshop',
    kind: 'booking',
    outgoingLinks: const [],
  ),
  NoteRef(
    id: 'olt-place-7',
    path: 'olt:places/7',
    title: 'Main lab',
    kind: 'place',
    outgoingLinks: const [],
  ),
  NoteRef(
    id: 'olt-idea-9',
    path: 'olt:ideas/9',
    title: 'An idea',
    kind: 'idea',
    outgoingLinks: const [],
  ),
];

void main() {
  group('relationCandidates', () {
    test('exceptPath leaves out the note at that path and nothing else', () {
      const column = TableColumn('part_of', ColumnType.entity);
      final all = relationCandidates(_notes, _ontology, column, '');
      final result = relationCandidates(
        _notes,
        _ontology,
        column,
        '',
        exceptPath: 'org1.typ',
      );
      expect(all.map((note) => note.id), contains('org1'));
      expect(
        result.map((note) => note.id),
        all.map((note) => note.id).where((id) => id != 'org1'),
      );
    });

    test('range includes its subclasses and excludes other kinds', () {
      final result = relationCandidates(
        _notes,
        _ontology,
        const TableColumn(
          'organization',
          ColumnType.entity,
          range: 'organization',
          multiple: true,
        ),
        '',
      );
      expect(result.map((note) => note.id), ['org1', 'company1']);
    });

    test('excludes linked ids but does not resolve linked titles', () {
      final byId = relationCandidates(
        _notes,
        _ontology,
        const TableColumn(
          'organization',
          ColumnType.entity,
          range: 'organization',
        ),
        '[[org1|Acme]]',
      );
      final byTitle = relationCandidates(
        _notes,
        _ontology,
        const TableColumn(
          'organization',
          ColumnType.entity,
          range: 'organization',
        ),
        '[[Acme]]',
      );
      expect(byId.map((note) => note.id), ['company1']);
      expect(byTitle.map((note) => note.id), ['org1', 'company1']);
    });

    test('unranged fields include non-structural kinds', () {
      final result = relationCandidates(
        _notes,
        _ontology,
        const TableColumn('related', ColumnType.entity),
        '',
      );
      // sorted by title: Acme, Ada, Northwind
      expect(result.map((note) => note.id), ['org1', 'person1', 'company1']);
    });

    test('sorts case-insensitively and omits empty ids', () {
      final notes = [
        _note('z', 'zebra', 'organization'),
        _note('a', 'apple', 'organization'),
        _note('m', 'Mango', 'organization'),
        _note('', 'Apricot', 'organization'),
      ];
      final result = relationCandidates(
        notes,
        _ontology,
        const TableColumn(
          'organization',
          ColumnType.entity,
          range: 'organization',
        ),
        '',
      );
      expect(result.map((note) => note.title), ['apple', 'Mango', 'zebra']);
    });

    test(
      'unranged fields include external non-structural notes in title order (an idea is structural)',
      () {
        final result = relationCandidates(
          _notes,
          _ontology,
          const TableColumn('related', ColumnType.entity),
          '',
          external: _externalNotes,
        );
        expect(result.map((note) => note.title), [
          'Acme',
          'Ada',
          'Main lab',
          'Northwind',
          'Workshop',
        ]);
      },
    );

    test('external notes follow the field range', () {
      final place = relationCandidates(
        _notes,
        _ontology,
        const TableColumn('place', ColumnType.entity, range: 'place'),
        '',
        external: _externalNotes,
      );
      final organization = relationCandidates(
        _notes,
        _ontology,
        const TableColumn(
          'organization',
          ColumnType.entity,
          range: 'organization',
        ),
        '',
        external: _externalNotes,
      );
      final booking = relationCandidates(
        _notes,
        _ontology,
        const TableColumn('booking', ColumnType.entity, range: 'booking'),
        '',
        external: _externalNotes,
      );
      expect(place.map((note) => note.id), ['olt-place-7']);
      expect(
        organization
            .map((note) => note.id)
            .where((id) => id.startsWith('olt-')),
        isEmpty,
      );
      expect(booking.map((note) => note.id), ['olt-activity-3']);
    });

    test('excludes linked and exceptPath external notes', () {
      final linked = relationCandidates(
        _notes,
        _ontology,
        const TableColumn('place', ColumnType.entity, range: 'place'),
        '[[olt-place-7|Main lab]]',
        external: _externalNotes,
      );
      final excepted = relationCandidates(
        _notes,
        _ontology,
        const TableColumn('place', ColumnType.entity, range: 'place'),
        '',
        exceptPath: 'olt:places/7',
        external: _externalNotes,
      );
      expect(linked, isEmpty);
      expect(excepted, isEmpty);
    });
  });

  group('pickRelation', () {
    Future<({Future<NoteRef?> result, int Function() createCalls})> openPicker(
      WidgetTester tester, {
      Size size = const Size(800, 600),
      Rect? anchor,
      Future<NoteRef?> Function(String title)? create,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<NoteRef?>? result;
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => result = pickRelation(
                  context,
                  column: const TableColumn(
                    'organization',
                    ColumnType.entity,
                    label: 'Organization',
                  ),
                  candidates: _notes,
                  create: (title) {
                    calls++;
                    return create?.call(title) ?? Future.value(null);
                  },
                  anchor: anchor,
                ),
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      return (result: result!, createCalls: () => calls);
    }

    testWidgets('small screen opens a headed bottom sheet without hint', (
      tester,
    ) async {
      await openPicker(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      // 'Organization' is also the subtitle of a row: look for the header.
      expect(
        find.ancestor(
          of: find.text('Organization'),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.header == true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Dismiss to use no filter'), findsNothing);
    });

    testWidgets('popover only opens with an anchor on a wide screen', (
      tester,
    ) async {
      final anchor = Rect.fromLTWH(100, 100, 48, 48);
      await openPicker(tester, size: const Size(1280, 800), anchor: anchor);
      expect(find.byKey(const ValueKey('note-picker-popover')), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('wide screen without anchor opens a sheet', (tester) async {
      await openPicker(tester, size: const Size(1280, 800));
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('note-picker-popover')), findsNothing);
    });

    testWidgets('narrow screen with anchor opens a sheet', (tester) async {
      await openPicker(tester, anchor: Rect.fromLTWH(100, 100, 48, 48));
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('note-picker-popover')), findsNothing);
    });

    testWidgets('tapping a note returns that note', (tester) async {
      final picker = await openPicker(tester);
      await tester.tap(find.text('Acme'));
      await tester.pumpAndSettle();
      expect(await picker.result, same(_notes.first));
    });

    testWidgets('typed unmatched title creates once and returns created note', (
      tester,
    ) async {
      final created = _note('new', 'Quill Gui', 'organization');
      final picker = await openPicker(tester, create: (_) async => created);
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      expect(find.text("Create 'Quill Gui'"), findsOneWidget);
      await tester.tap(find.text("Create 'Quill Gui'"));
      await tester.pumpAndSettle();
      expect(picker.createCalls(), 1);
      expect(await picker.result, same(created));
    });

    testWidgets('exact title in another case has no create row', (
      tester,
    ) async {
      await openPicker(tester);
      await tester.enterText(find.byType(TextField), 'aCmE');
      await tester.pumpAndSettle();
      expect(find.text("Create 'aCmE'"), findsNothing);
      expect(
        find.descendant(of: find.byType(ListTile), matching: find.text('Acme')),
        findsOneWidget,
      );
    });

    testWidgets('dismissing returns null without creating', (tester) async {
      final picker = await openPicker(tester);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(await picker.result, isNull);
      expect(picker.createCalls(), 0);
    });
  });

  group('on a phone', () {
    const organization = TableColumn(
      'organization',
      ColumnType.entity,
      label: 'Organization',
      range: 'organization',
      multiple: true,
    );

    Future<void> openPhonePicker(
      WidgetTester tester, {
      Size size = const Size(400, 800),
      Rect? anchor,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => pickRelation(
                  context,
                  column: organization,
                  candidates: _notes,
                  create: (_) async => null,
                  anchor: anchor,
                ),
                child: const Text('Open phone picker'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open phone picker'));
      await tester.pumpAndSettle();
    }

    testWidgets('sheet and visible rows stay above the keyboard', (
      tester,
    ) async {
      await openPhonePicker(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      expect(tester.getBottomLeft(find.byType(TextField)).dy, lessThan(500));
      expect(
        tester.getBottomLeft(find.byType(ListTile).last).dy,
        lessThan(500),
      );
    });

    testWidgets(
      'without a keyboard inset the sheet reaches the screen bottom',
      (tester) async {
        await openPhonePicker(tester);
        expect(tester.getBottomLeft(find.byType(BottomSheet)).dy, 800);
      },
    );

    testWidgets('typed create row names the organization it creates', (
      tester,
    ) async {
      await openPhonePicker(tester);
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      expect(find.text("Create 'Quill Gui'"), findsOneWidget);
      expect(find.text('New organization'), findsOneWidget);
    });

    testWidgets('popover create row can show its subtitle', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showNotePickerPopover(
                  context,
                  anchor: const Rect.fromLTWH(100, 100, 48, 48),
                  notes: const [],
                  createLabelFor: (typed) => "Create '$typed'",
                  createSubtitle: 'New organization',
                ),
                child: const Text('Open popover'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open popover'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      expect(find.text('New organization'), findsOneWidget);
    });

    testWidgets('createLabel alone has no second line', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Scaffold(
            body: NotePickerSheet(notes: const [], createLabel: 'Create note'),
          ),
        ),
      );
      expect(find.text('Create note'), findsOneWidget);
      expect(find.text('New organization'), findsNothing);
    });
  });

  group('relationPickerFor', () {
    Future<({Future<NoteRef?> result, int Function() createCalls})> openPicker(
      WidgetTester tester, {
      required TableColumn column,
      required String cell,
      List<NoteRef>? notes,
      Size size = const Size(800, 600),
      Rect? anchor,
      String? rowPath,
      bool allowCreate = true,
      Future<NoteRef?> Function(String title, String kind)? create,
      Iterable<NoteRef> Function()? external,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<NoteRef?>? result;
      var calls = 0;
      final PickRelation picker = relationPickerFor(
        notes: () => notes ?? _notes,
        external: external,
        ontology: _ontology,
        createNote: (title, kind) {
          calls++;
          return create?.call(title, kind) ?? Future.value(null);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => result = picker(
                  context,
                  column,
                  cell,
                  anchor: anchor,
                  rowPath: rowPath,
                  allowCreate: allowCreate,
                ),
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      return (result: result!, createCalls: () => calls);
    }

    const organization = TableColumn(
      'organization',
      ColumnType.entity,
      label: 'Organization',
      range: 'organization',
      multiple: true,
    );

    testWidgets('a field without a range never lists the edited note', (
      tester,
    ) async {
      await openPicker(
        tester,
        column: const TableColumn('part_of', ColumnType.entity),
        cell: '',
        rowPath: 'org1.typ',
      );
      expect(find.text('Acme'), findsNothing);
      expect(find.text('Ada'), findsOneWidget);
    });

    testWidgets('lists matching kinds and excludes linked notes', (
      tester,
    ) async {
      await openPicker(tester, column: organization, cell: '[[org1|Acme]]');
      expect(find.text('Northwind'), findsOneWidget);
      expect(find.text('Acme'), findsNothing);
      expect(find.text('Ada'), findsNothing);
    });

    testWidgets('tapping a listed note returns it', (tester) async {
      final picker = await openPicker(tester, column: organization, cell: '');
      await tester.tap(find.text('Acme'));
      await tester.pumpAndSettle();
      expect(await picker.result, same(_notes.first));
    });

    testWidgets('typed title creates a note of the range once', (tester) async {
      final created = _note('new', 'Quill Gui', 'organization');
      final picker = await openPicker(
        tester,
        column: organization,
        cell: '',
        create: (_, _) async => created,
      );
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      await tester.tap(find.text("Create 'Quill Gui'"));
      await tester.pumpAndSettle();
      expect(picker.createCalls(), 1);
      expect(await picker.result, same(created));
    });

    testWidgets('allowCreate false hides the create row', (tester) async {
      await openPicker(
        tester,
        column: organization,
        cell: '',
        allowCreate: false,
      );
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      expect(find.text("Create 'Quill Gui'"), findsNothing);
    });

    testWidgets('existing exact title is returned even when not offered', (
      tester,
    ) async {
      final person = _note('person2', 'Quill Gui', 'person');
      final personPicker = await openPicker(
        tester,
        column: organization,
        cell: '',
        notes: [..._notes, person],
        create: (_, _) async => _note('new', 'Quill Gui', 'organization'),
      );
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      expect(find.text("Create 'Quill Gui'"), findsOneWidget);
      await tester.tap(find.text("Create 'Quill Gui'"));
      await tester.pumpAndSettle();
      expect(personPicker.createCalls(), 1);
      expect((await personPicker.result)?.kind, 'organization');

      final linkedOrganization = _note('org2', 'Quill Gui', 'company');
      final linkedPicker = await openPicker(
        tester,
        column: organization,
        cell: '[[org2|Quill Gui]]',
        notes: [..._notes, linkedOrganization],
      );
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      expect(find.text("Create 'Quill Gui'"), findsOneWidget);
      await tester.tap(find.text("Create 'Quill Gui'"));
      await tester.pumpAndSettle();
      expect(linkedPicker.createCalls(), 0);
      expect(await linkedPicker.result, same(linkedOrganization));
    });

    testWidgets('unranged field lists entities and never offers creation', (
      tester,
    ) async {
      await openPicker(
        tester,
        column: const TableColumn(
          'part_of',
          ColumnType.entity,
          label: 'Part of',
          multiple: true,
        ),
        cell: '',
      );
      expect(find.text('Acme'), findsOneWidget);
      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('A note'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      expect(find.text("Create 'Quill Gui'"), findsNothing);
    });

    testWidgets('null create result is returned as null', (tester) async {
      final picker = await openPicker(tester, column: organization, cell: '');
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pumpAndSettle();
      await tester.tap(find.text("Create 'Quill Gui'"));
      await tester.pumpAndSettle();
      expect(await picker.result, isNull);
    });

    testWidgets('wide anchored picker uses a popover', (tester) async {
      await openPicker(
        tester,
        column: organization,
        cell: '',
        size: const Size(1280, 800),
        anchor: Rect.fromLTWH(100, 100, 48, 48),
      );
      expect(find.byKey(const ValueKey('note-picker-popover')), findsOneWidget);
    });

    testWidgets('external entities reach the picker only when supplied', (
      tester,
    ) async {
      const place = TableColumn(
        'place',
        ColumnType.entity,
        label: 'Place',
        range: 'place',
      );
      await openPicker(
        tester,
        column: place,
        cell: '',
        external: () => _externalNotes,
      );
      expect(find.text('Main lab'), findsOneWidget);
    });

    testWidgets('without external entities the picker does not list them', (
      tester,
    ) async {
      await openPicker(
        tester,
        column: const TableColumn(
          'place',
          ColumnType.entity,
          label: 'Place',
          range: 'place',
        ),
        cell: '',
      );
      expect(find.text('Main lab'), findsNothing);
    });

    testWidgets(
      'an external entity with the typed title hides the create row',
      (tester) async {
        const place = TableColumn(
          'place',
          ColumnType.entity,
          label: 'Place',
          range: 'place',
        );
        await openPicker(
          tester,
          column: place,
          cell: '',
          external: () => _externalNotes,
        );
        await tester.enterText(find.byType(TextField), 'Main lab');
        await tester.pumpAndSettle();
        // Same rule as for a vault note: the exact title is offered to pick,
        // so there is no create row that would make a duplicate page.
        expect(find.text('Main lab'), findsNWidgets(2)); // typed text and row
        expect(find.text("Create 'Main lab'"), findsNothing);
      },
    );

    testWidgets('a typed new title still creates a vault page', (tester) async {
      await openPicker(
        tester,
        column: const TableColumn(
          'place',
          ColumnType.entity,
          label: 'Place',
          range: 'place',
        ),
        cell: '',
        external: () => _externalNotes,
      );
      await tester.enterText(find.byType(TextField), 'Annex');
      await tester.pumpAndSettle();
      expect(find.text("Create 'Annex'"), findsOneWidget);
    });
  });
}
