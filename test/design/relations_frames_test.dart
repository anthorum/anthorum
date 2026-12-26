import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/record_peek.dart';
import 'package:anthorum/table/relation_picker.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/entity_relationships.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _orgColumn = TableColumn(
  'organization',
  ColumnType.entity,
  label: 'Organization',
  range: 'organization',
  multiple: true,
);
const _partOfColumn = TableColumn(
  'part_of',
  ColumnType.entity,
  label: 'Part of',
  multiple: true,
);

class _People implements TableSource {
  _People({this.peek = false});

  final bool peek;

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: [
      const TableColumn(
        'title',
        ColumnType.text,
        label: 'Name',
        readOnly: true,
      ),
      if (peek)
        const TableColumn('nickname', ColumnType.text, label: 'Nickname'),
      if (!peek) _orgColumn,
      const TableColumn('email', ColumnType.email, label: 'Email'),
      const TableColumn(
        'role',
        ColumnType.select,
        label: 'Role',
        options: ['Engineer', 'Designer', 'Advisor'],
      ),
      if (peek) _orgColumn,
      _partOfColumn,
      const TableColumn('phone', ColumnType.text, label: 'Phone'),
      const TableColumn('contact', ColumnType.date, label: 'Last contact'),
      const TableColumn('news', ColumnType.checkbox, label: 'Newsletter'),
    ],
    rows: [
      [
        'Mara Voss',
        if (peek) 'Mara',
        if (!peek) '[[o1|Northwind Labs]], [[o2|Harbor Press]]',
        'mara.voss@example.org',
        'Engineer',
        if (peek) '[[o1|Northwind Labs]], [[o2|Harbor Press]]',
        '[[t1|Platform team]]',
        '',
        '2026-03-12',
        'true',
      ],
      [
        'Teo Brandt',
        if (peek) '',
        if (!peek) '[[o3|Quill Guild]]',
        'teo@example.org',
        'Designer',
        if (peek) '[[o3|Quill Guild]]',
        '',
        '',
        '',
        'false',
      ],
      [
        'Ines Okafor',
        if (peek) '',
        if (!peek) '',
        'ines@example.org',
        'Advisor',
        if (peek) '',
        '',
        '',
        '',
        'false',
      ],
    ],
    rowPaths: const ['notes/mara.typ', 'notes/teo.typ', 'notes/ines.typ'],
    rowModified: [DateTime(2026, 3, 29).millisecondsSinceEpoch, null, null],
    fixedLinks: const {
      0: {
        'part_of': {'t1'},
      },
    },
    fixedColumns: true,
  );

  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

NoteRef _note(
  String id,
  String title,
  String kind, {
  List<String> partOf = const [],
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
  partOf: partOf,
  properties: properties,
);

final _ontology = Ontology([
  kCoreOntology,
  {
    'slots': {
      'organization': {
        'type': 'entity',
        'range': 'organization',
        'label': 'Organization',
      },
      'employer': {
        'type': 'entity',
        'range': 'organization',
        'label': 'Employer',
        'max': 1,
      },
    },
    'classes': {
      'person': {
        'fields': ['organization', 'employer'],
      },
      'paper': {
        'fields': ['organization'],
      },
    },
  },
]);

// Organizations the picker offers.
final _orgs = [
  _note('o1', 'Northwind Labs', 'organization'),
  _note('o2', 'Harbor Press', 'organization'),
  _note('o3', 'Quill Guild', 'organization'),
  _note('o4', 'Quill Guild Studio', 'organization', partOf: ['o3']),
];

void main() {
  final frames =
      (jsonDecode(File('design/screens.json').readAsStringSync())
              as Map)['frames']
          as Map;
  PickRelation picker() => relationPickerFor(
    notes: () => _orgs,
    ontology: _ontology,
    createNote: (title, kind) async => null,
  );

  Future<void> setUpScreen(
    WidgetTester tester,
    Size size,
    Widget home,
    Brightness brightness, {
    TargetPlatform? platform,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var theme = anthorumTheme(brightness);
    if (platform != null) theme = theme.copyWith(platform: platform);
    await tester.pumpWidget(MaterialApp(theme: theme, home: home));
    await tester.pumpAndSettle();
  }

  Future<void> entityPage(WidgetTester tester, Brightness brightness) async {
    final northwind = _note(
      'o1',
      'Northwind Labs',
      'organization',
      partOf: ['hg'],
      properties: {
        'Website': 'northwind.example.org',
        'Industry': 'Software',
        'Founded': '2014-09-04',
      },
    );
    final people = [
      for (var i = 0; i < 12; i++)
        _note(
          'p$i',
          [
                'Mara Voss',
                'Ines Okafor',
                'Omar Reyes',
                'Hana Kovac',
                'Sven Lindgren',
              ][i % 5] +
              (i < 5 ? '' : ' $i'),
          'person',
          properties: {
            'organization': ['[[o1|Northwind Labs]]'],
            'role': [
              'Engineer',
              'Designer',
              'Advisor',
              'Engineer',
              'Editor',
            ][i % 5],
            if (i < 3) 'employer': '[[o1|Northwind Labs]]',
          },
        ),
    ];
    final notes = [
      northwind,
      _note('hg', 'Harbor Group', 'organization'),
      _note('c1', 'Platform team', 'team', partOf: ['o1']),
      _note('c2', 'Press desk', 'team', partOf: ['o1']),
      _note('c3', 'Archive', 'team', partOf: ['o1']),
      ...people,
      for (var i = 0; i < 4; i++)
        _note(
          'a$i',
          'Paper $i',
          'paper',
          properties: {
            'organization': ['[[o1|Northwind Labs]]'],
          },
        ),
    ];
    final index = VaultIndex(
      notesByPath: {for (final n in notes) n.path: n},
      backlinksByTarget: {
        northwind.path: [
          for (final n in notes)
            if (n.properties.containsKey('organization')) n.path,
        ],
      },
    );
    await setUpScreen(
      tester,
      const Size(360, 800),
      Scaffold(
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The app bar's title and kind (EP.1), as the shell draws them.
                Builder(
                  builder: (context) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Northwind Labs',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        'Organization',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                EntityHeader(
                  note: northwind,
                  onOpenUrl: (_) {},
                  relationships: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: kSpace12),
                    child: EntityRelationships(
                      note: northwind,
                      index: index,
                      ontology: _ontology,
                      kindTitle: (kind) =>
                          {
                            'person': 'People',
                            'paper': 'Papers',
                            'organization': 'Organizations',
                          }[kind] ??
                          kind,
                      onAdd: () {},
                      onRemove: (_) {},
                      onOpen: (_) {},
                      onOpenRelationTable: (_, _) {},
                    ),
                  ),
                ),
                const Text(
                  'Product studio building planning tools for small research teams.',
                ),
                const Text(
                  'Main contact for the 2026 partnership is Mara Voss.',
                ),
                const Text(
                  'Quarterly review is the first Tuesday of each month.',
                ),
              ],
            ),
          ),
        ),
      ),
      brightness,
    );
  }

  for (final frame in [
    'db_relation_picker_phone',
    'db_relation_picker_desktop',
    'db_reverse_list_sheet',
    'db_peek_relations',
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name}', (tester) async {
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        final size = spec['size'] == 'desktop'
            ? const Size(1280, 800)
            : const Size(360, 800);
        if (frame == 'db_reverse_list_sheet') {
          await entityPage(tester, brightness);
          if (find.text('Hide details').evaluate().isEmpty) {
            await tester.tap(find.byKey(const Key('entity-details-toggle')));
            await tester.pumpAndSettle();
          }
          // The chip row scrolls sideways on one line (EP.2).
          await tester.ensureVisible(
            find.textContaining('People (Organization)'),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('People (Organization)'));
          await tester.pumpAndSettle();
        } else {
          final controller = DatabaseController(
            _People(peek: frame == 'db_peek_relations'),
            clock: () => DateTime(2026, 3, 30),
          );
          await controller.load();
          addTearDown(controller.dispose);
          final desktop = frame == 'db_relation_picker_desktop';
          await setUpScreen(
            tester,
            size,
            Scaffold(
              body: DatabaseScreen(
                controller: controller,
                title: 'People',
                kind: 'person',
                icon: Icons.people,
                initialLayout: desktop ? ViewLayout.table : ViewLayout.cards,
                onNew: () {},
                onOpenPath: (_) {},
                pickRelation: picker(),
              ),
            ),
            brightness,
            platform: desktop ? TargetPlatform.macOS : null,
          );
          final context = tester.element(find.byType(DatabaseScreen));
          if (frame == 'db_peek_relations') {
            unawaited(
              showRecordPeek(
                context,
                controller: controller,
                row: 0,
                pickRelation: picker(),
              ),
            );
          } else if (desktop) {
            await tester.tap(find.byKey(const Key('grid-cell-0-0')));
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const Key('grid-cell-0-1')),
              kind: ui.PointerDeviceKind.mouse,
            );
          } else {
            unawaited(
              picker()(
                context,
                _orgColumn,
                '[[o1|Northwind Labs]]',
                rowPath: null,
              ),
            );
          }
          await tester.pumpAndSettle();
          if (frame != 'db_peek_relations') {
            await tester.enterText(find.byType(TextField).last, 'Quill Gui');
            await tester.pumpAndSettle();
          }
        }
        final drift =
            ((frames[frame] as Map)['knownDrift'] as List? ?? const [])
                .cast<String>()
                .toSet();
        // Texts on one chip row: their boxes differ in height, so top-then-
        // left order does not follow the row; check them in any order.
        final unordered =
            ((frames[frame] as Map)['unordered'] as List? ?? const [])
                .cast<String>()
                .toSet();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          knownDrift: drift,
          unordered: unordered,
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
