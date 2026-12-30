import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/property_pill.dart';
import 'package:anthorum_ui/ds/record_properties.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/linked_references.dart';
import 'package:anthorum_ui/table/record_peek.dart' show PickRelation;
import 'package:anthorum_core/table.dart';

NoteRef _note({
  required String id,
  required String title,
  String kind = 'note',
  List<String> aliases = const [],
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  aliases: aliases,
  properties: properties,
  outgoingLinks: const [],
);

final _loans = ExtensionLine(Surface.entityLoans, 'entity-loans', (_) async {});

void main() {
  group('link fields', () {
    const organization = TableColumn(
      'organization',
      ColumnType.entity,
      label: 'Organization',
      multiple: true,
    );
    NoteRef note() => _note(
      id: 'link-header',
      title: 'Link header',
      properties: {
        'organization': ['[[o1|Old label]]', '[[Nobody]]'],
      },
    );
    ({String id, String title})? resolve(String target) =>
        target == 'o1' ? (id: 'o1', title: 'Acme') : null;

    Future<void> pumpHeader(
      WidgetTester tester, {
      ResolveLink? resolver,
      PickRelation? picker,
      String? lockedReason,
      void Function(String, String)? changed,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntityHeader(
              note: note(),
              onOpenUrl: (_) {},
              columns: const [
                TableColumn('Title', ColumnType.text, readOnly: true),
                organization,
              ],
              resolveLink: resolver,
              pickRelation: picker,
              lockedReason: lockedReason,
              onPropertyChanged: changed,
            ),
          ),
        ),
      );
      // The expanded state is kept per note id for the session, so only the
      // first pump of this note finds the collapsed toggle.
      if (find.text('Details (1)').evaluate().isNotEmpty) {
        await tester.tap(find.text('Details (1)'));
        await tester.pump();
      }
    }

    testWidgets('resolves link labels without exposing stored ids', (
      tester,
    ) async {
      await pumpHeader(tester, resolver: resolve);
      expect(find.text('Acme'), findsOneWidget);
      expect(find.text('Nobody'), findsOneWidget);
      final pageText = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data ?? '')
          .join(' ');
      expect(pageText, isNot(contains('o1')));
      expect(pageText, isNot(contains('Old label')));
      expect(pageText, isNot(contains('[[')));
    });

    testWidgets('picker enables remove and add controls', (tester) async {
      await pumpHeader(
        tester,
        resolver: resolve,
        picker: (_, _, _, {anchor, rowPath, allowCreate = true}) async => null,
      );
      expect(find.byKey(const Key('link-remove-o1')), findsOneWidget);
      expect(find.byKey(const Key('link-add-organization')), findsOneWidget);
    });

    testWidgets('adding a relation sends the resolved cell and appends it', (
      tester,
    ) async {
      final changed = <(String, String)>[];
      final picks = <(TableColumn, String, String?)>[];
      await pumpHeader(
        tester,
        resolver: resolve,
        picker: (_, column, cell, {anchor, rowPath, allowCreate = true}) async {
          picks.add((column, cell, rowPath));
          return NoteRef(
            id: 'o2',
            path: 'notes/o2.typ',
            title: 'Beta, Inc.',
            kind: 'organization',
            outgoingLinks: const [],
          );
        },
        changed: (key, text) => changed.add((key, text)),
      );
      await tester.tap(find.byKey(const Key('link-add-organization')));
      await tester.pump();
      expect(picks, [
        (organization, '[[o1|Acme]], [[Nobody]]', 'notes/link-header.typ'),
      ]);
      expect(changed, [
        ('organization', '[[o1|Acme]], [[Nobody]], [[o2|Beta, Inc.]]'),
      ]);
    });

    testWidgets('removing a relation keeps the remaining serialized link', (
      tester,
    ) async {
      final changed = <(String, String)>[];
      await pumpHeader(
        tester,
        resolver: resolve,
        picker: (_, _, _, {anchor, rowPath, allowCreate = true}) async => null,
        changed: (key, text) => changed.add((key, text)),
      );
      await tester.tap(find.byKey(const Key('link-remove-o1')));
      expect(changed, [('organization', '[[Nobody]]')]);
    });

    testWidgets('locked or unpickable links have no edit controls', (
      tester,
    ) async {
      for (final options in [
        (picker: true, locked: true),
        (picker: false, locked: false),
      ]) {
        await pumpHeader(
          tester,
          resolver: resolve,
          picker: options.picker
              ? (_, _, _, {anchor, rowPath, allowCreate = true}) async => null
              : null,
          lockedReason: options.locked ? 'pack' : null,
        );
        expect(find.byKey(const Key('link-remove-o1')), findsNothing);
        expect(find.byKey(const Key('link-add-organization')), findsNothing);
      }
    });

    testWidgets('without a resolver shows the stored link targets', (
      tester,
    ) async {
      await pumpHeader(tester);
      // As before W56.26b: without a resolver the targets show as plain text.
      expect(find.text('o1, Nobody'), findsOneWidget);
      expect(find.text('Acme'), findsNothing);
    });
  });

  testWidgets('narrow header is one row with every action (EP.7)', (
    tester,
  ) async {
    // Compact UI: on a 360 x 800 phone the collapsed header is the chip row
    // (48) and its divider (1), however many actions the page has. Title and
    // kind are in the app bar; Board, Fill info and the rest sit in More.
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: EntityHeader(
              note: _note(
                id: 'tylog',
                title: 'TyLog',
                kind: 'project',
                aliases: ['Typst log'],
              ),
              onOpenUrl: (_) {},
              onOpenBoard: () => opened.add('Board'),
              onOpenTimeline: () {},
              onFillInfo: () {},
              extensionActions: [(_loans, () {})],
              onEditDetails: () {},
              onChangeKindIcon: () {},
              onGithubChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(EntityHeader)).height, lessThan(50));
    expect(find.text('TyLog'), findsNothing);
    expect(find.text('Mark public to search the web'), findsNothing);
    expect(find.byKey(const Key('entity-timeline')), findsOneWidget);
    expect(find.byKey(const Key('entity-board-button')), findsNothing);
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('entity-kind-icon')), findsOneWidget);
    await tester.tap(find.byKey(const Key('entity-board-button')));
    await tester.pumpAndSettle();
    expect(opened, ['Board']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('header Edit opens the one details editor', (tester) async {
    var edits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: _note(id: 'empty', title: 'Empty', kind: 'person'),
            onOpenUrl: (_) {},
            onEditDetails: () => edits++,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-edit-details')));
    await tester.pumpAndSettle();
    expect(edits, 1);
  });

  testWidgets('event header offers Add to Google Calendar', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: _note(
              id: 'jantar',
              title: 'Jantar',
              kind: 'event',
              properties: {'start': '2026-11-12T20:30'},
            ).copyWith(date: '2026-11-12'),
            onOpenUrl: opened.add,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-google-calendar')));
    await tester.pumpAndSettle();
    expect(opened.single, startsWith('https://calendar.google.com/'));
    expect(opened.single, contains('20261112T203000'));
  });

  testWidgets('EntityHeader shows aliases + a tappable email', (tester) async {
    final tapped = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: _note(
              id: 'fabricio',
              title: 'Fabricio Mardel',
              kind: 'person',
              aliases: ['Fabricio'],
              properties: {'email': 'fabricio@example.com'},
            ),
            onOpenUrl: tapped.add,
          ),
        ),
      ),
    );
    // Title and kind are in the app bar, not repeated here (EP.1).
    expect(find.text('Fabricio Mardel'), findsNothing);
    expect(find.text('Person'), findsNothing);
    // Collapsed by default: details stay hidden so the body is on screen.
    expect(find.text('Fabricio'), findsNothing);
    expect(find.text('fabricio@example.com'), findsNothing);
    expect(find.text('person'), findsNothing); // kind tag is not repeated
    await tester.tap(find.text('Details (2)'));
    await tester.pump();
    expect(find.text('Fabricio'), findsOneWidget); // alias chip
    expect(find.text('fabricio@example.com'), findsOneWidget);
    await tester.tap(find.text('fabricio@example.com'));
    expect(tapped, ['mailto:fabricio@example.com']);
    await tester.tap(find.text('Hide details'));
    await tester.pump();
    expect(find.text('fabricio@example.com'), findsNothing);
  });

  testWidgets('entity header uses pills and has no card or chips', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: _note(
              id: 'pills-header',
              title: 'Fabricio Mardel',
              kind: 'person',
              aliases: ['Fabricio'],
            ),
            onOpenUrl: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Details (1)'));
    await tester.pump();
    final header = find.byType(EntityHeader);
    expect(
      find.descendant(of: header, matching: find.byType(Card)),
      findsNothing,
    );
    expect(
      find.descendant(of: header, matching: find.byType(Chip)),
      findsNothing,
    );
    final pill = tester.widget<PropertyPill>(
      find.descendant(of: header, matching: find.byType(PropertyPill)),
    );
    expect(pill.label, 'Fabricio');
    expect(pill.tone, PropertyPillTone.neutral);
    expect(pill.onTap, isNull);
  });

  testWidgets('columns render editable record properties', (tester) async {
    final changed = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: _note(
              id: 'columns-header',
              title: 'Ada Lovelace',
              kind: 'person',
              properties: {'email': 'ada@example.com'},
            ),
            onOpenUrl: (_) {},
            columns: const [
              TableColumn('Title', ColumnType.text, readOnly: true),
              TableColumn('email', ColumnType.text, label: 'Email'),
              TableColumn('role', ColumnType.text, label: 'Role'),
            ],
            onPropertyChanged: (key, text) => changed.add((key, text)),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Details (1)'));
    await tester.pump();
    expect(find.byType(RecordProperties), findsOneWidget);
    await tester.tap(find.text('ada@example.com'));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('property-edit')),
      'new@example.com',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(changed, [('email', 'new@example.com')]);
  });

  testWidgets('locked entity header fields are read-only', (tester) async {
    final changed = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: _note(
              id: 'locked-header',
              title: 'Locked',
              properties: {'role': 'Writer'},
            ),
            onOpenUrl: (_) {},
            columns: const [
              TableColumn('Title', ColumnType.text, readOnly: true),
              TableColumn('role', ColumnType.text),
              TableColumn('empty', ColumnType.text),
            ],
            lockedReason: 'pack',
            onPropertyChanged: (key, text) => changed.add((key, text)),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Details (1)'));
    await tester.pump();
    await tester.tap(find.text('Writer'));
    await tester.pump();
    expect(find.byKey(const Key('property-edit')), findsNothing);
    // A locked, empty field offers no "+ add" to tap.
    expect(find.byKey(const Key('property-add')), findsNothing);
    expect(changed, isEmpty);
  });

  testWidgets(
    'typed URL and email properties open, empty values have no button',
    (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntityHeader(
              note: _note(
                id: 'typed-links',
                title: 'Typed links',
                properties: {
                  'website': 'https://example.com',
                  'email': 'a@example.com',
                },
              ),
              onOpenUrl: opened.add,
              columns: const [
                TableColumn('Title', ColumnType.text, readOnly: true),
                TableColumn('website', ColumnType.url),
                TableColumn('email', ColumnType.email),
                TableColumn('empty', ColumnType.url),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Details (2)'));
      await tester.pump();
      final website = find.byKey(const Key('property-open-website'));
      final email = find.byKey(const Key('property-open-email'));
      expect(website, findsOneWidget);
      expect(email, findsOneWidget);
      expect(find.byKey(const Key('property-open-empty')), findsNothing);
      await tester.tap(website);
      await tester.tap(email);
      expect(opened, ['https://example.com', 'mailto:a@example.com']);
    },
  );

  testWidgets('a header given no columns shows the page\'s own details', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: _note(
              id: 'legacy-header',
              title: 'Ada Lovelace',
              kind: 'person',
              properties: {'email': 'ada@example.com'},
            ),
            onOpenUrl: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Details (1)'));
    await tester.pump();
    expect(find.text('ada@example.com'), findsOneWidget);
    expect(find.text('+ add'), findsNothing);
  });

  testWidgets('LinkedReferences shows the referencing note + mention excerpt', (
    tester,
  ) async {
    const index = VaultIndex(
      notesByPath: {
        'daily/2026-07-21.typ': NoteRef(
          id: '2026-07-21',
          path: 'daily/2026-07-21.typ',
          title: '2026-07-21',
          kind: 'daily',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: {},
    );
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkedReferences(
            initiallyExpanded: true,
            backlinks: const ['daily/2026-07-21.typ'],
            index: index,
            targets: const {'fabricio', 'fabricio mardel'},
            readSource: (path) async =>
                'met #tylog.ref-note("fabricio")[Fabricio] about the launch',
            onOpenPath: opened.add,
          ),
        ),
      ),
    );
    await tester.pump(); // resolve the source future
    await tester.pump();
    expect(find.text('Pages that link here (1)'), findsOneWidget);
    expect(find.text('2026-07-21'), findsOneWidget);
    expect(find.text('met Fabricio about the launch'), findsOneWidget);
    await tester.tap(find.text('2026-07-21'));
    expect(opened, ['daily/2026-07-21.typ']);
  });
}
