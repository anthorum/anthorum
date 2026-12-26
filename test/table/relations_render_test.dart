// Draws the five screens of the relations release with real fonts and saves
// PNGs, for a look next to the frames of design/figcraft/specs. Skipped
// unless RENDER_DIR names a folder:
//
//   RENDER_DIR=/tmp/render flutter test test/table/relations_render_test.dart
//
// Fake data only.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [
      TableColumn('title', ColumnType.text, label: 'Name', readOnly: true),
      _orgColumn,
      TableColumn('email', ColumnType.email, label: 'Email'),
      TableColumn(
        'role',
        ColumnType.select,
        label: 'Role',
        options: ['Engineer', 'Designer', 'Advisor'],
      ),
      _partOfColumn,
      TableColumn('phone', ColumnType.text, label: 'Phone'),
      TableColumn('contact', ColumnType.date, label: 'Last contact'),
      TableColumn('news', ColumnType.checkbox, label: 'Newsletter'),
    ],
    rows: const [
      [
        'Mara Voss',
        '[[o1|Northwind Labs]], [[o2|Harbor Press]]',
        'mara.voss@example.org',
        'Engineer',
        '[[t1|Platform team]]',
        '',
        '2026-03-12',
        'true',
      ],
      [
        'Teo Brandt',
        '[[o3|Quill Guild]]',
        'teo@example.org',
        'Designer',
        '',
        '',
        '',
        'false',
      ],
      ['Ines Okafor', '', 'ines@example.org', 'Advisor', '', '', '', 'false'],
    ],
    rowPaths: const ['notes/mara.typ', 'notes/teo.typ', 'notes/ines.typ'],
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

Future<void> _loadFonts() async {
  // .../bin/cache/artifacts/engine/<platform>/flutter_tester
  final cache =
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/'
      'material_fonts';
  Future<ByteData> bytes(String name) async =>
      ByteData.sublistView(File('$cache/$name').readAsBytesSync());
  final roboto = FontLoader('Roboto')
    ..addFont(bytes('Roboto-Regular.ttf'))
    ..addFont(bytes('Roboto-Medium.ttf'))
    ..addFont(bytes('Roboto-Bold.ttf'));
  final icons = FontLoader('MaterialIcons')
    ..addFont(bytes('MaterialIcons-Regular.otf'));
  await roboto.load();
  await icons.load();
}

void main() {
  final dir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();

  Future<void> save(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> setUp(
    WidgetTester tester,
    Size size,
    Widget home,
    Brightness brightness, {
    TargetPlatform? platform,
  }) async {
    await tester.runAsync(_loadFonts);
    // Tests draw every shadow as a black outline unless told otherwise.
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var theme = anthorumTheme(brightness);
    if (platform != null) theme = theme.copyWith(platform: platform);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  PickRelation picker() => relationPickerFor(
    notes: () => _orgs,
    ontology: _ontology,
    createNote: (title, kind) async => null,
  );

  Future<DatabaseController> database(
    WidgetTester tester,
    Size size,
    Brightness brightness, {
    required ViewLayout layout,
    TargetPlatform? platform,
  }) async {
    final controller = DatabaseController(_People());
    await controller.load();
    await setUp(
      tester,
      size,
      Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          kind: 'person',
          icon: Icons.people,
          initialLayout: layout,
          onNew: () {},
          onOpenPath: (_) {},
          pickRelation: picker(),
        ),
      ),
      brightness,
      platform: platform,
    );
    return controller;
  }

  for (final brightness in Brightness.values) {
    final tag = brightness.name;

    testWidgets('relation picker on a phone, $tag', (tester) async {
      await database(
        tester,
        const Size(360, 800),
        brightness,
        layout: ViewLayout.cards,
      );
      final context = tester.element(find.byType(DatabaseScreen));
      // Left open on purpose: the picture shows the open sheet.
      unawaited(
        picker()(context, _orgColumn, '[[o1|Northwind Labs]]', rowPath: null),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Quill Gui');
      await tester.pumpAndSettle();
      await save(tester, 'relation-picker-phone-$tag');
    }, skip: dir == null);

    testWidgets('record sheet with relations, $tag', (tester) async {
      final controller = await database(
        tester,
        const Size(360, 800),
        brightness,
        layout: ViewLayout.cards,
      );
      final context = tester.element(find.byType(DatabaseScreen));
      unawaited(
        showRecordPeek(
          context,
          controller: controller,
          row: 0,
          pickRelation: picker(),
        ),
      );
      await tester.pumpAndSettle();
      await save(tester, 'peek-relations-$tag');
    }, skip: dir == null);

    testWidgets('relation picker on desktop, $tag', (tester) async {
      await database(
        tester,
        const Size(1280, 800),
        brightness,
        layout: ViewLayout.table,
        platform: TargetPlatform.macOS,
      );
      // A touch tap opens the side panel; a mouse click opens the picker.
      await tester.tap(find.byKey(const Key('grid-cell-0-0')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('grid-cell-0-1')),
        kind: ui.PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Quill Gui');
      await tester.pumpAndSettle();
      await save(tester, 'relation-picker-desktop-$tag');
    }, skip: dir == null);

    Future<void> entityPage(WidgetTester tester, Brightness brightness) async {
      final northwind = _note(
        'o1',
        'Northwind Labs',
        'organization',
        partOf: ['hg'],
      );
      final people = [
        for (var i = 0; i < 12; i++)
          _note(
            'p$i',
            ['Mara Voss', 'Ines Okafor', 'Omar Reyes', 'Hana Kovac'][i % 4] +
                (i < 4 ? '' : ' $i'),
            'person',
            properties: {
              'organization': ['[[o1|Northwind Labs]]'],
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
      await setUp(
        tester,
        const Size(360, 800),
        Scaffold(
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: EntityHeader(
                note: northwind,
                onOpenUrl: (_) {},
                relationships: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: kSpace12),
                  child: EntityRelationships(
                    note: northwind,
                    index: index,
                    ontology: _ontology,
                    kindTitle: (kind) =>
                        {'person': 'People', 'paper': 'Papers'}[kind] ?? kind,
                    onAdd: () {},
                    onRemove: (_) {},
                    onOpen: (_) {},
                    onOpenRelationTable: (_, _) {},
                  ),
                ),
              ),
            ),
          ),
        ),
        brightness,
      );
    }

    testWidgets('entity page with reverse chips, $tag', (tester) async {
      await entityPage(tester, brightness);
      await save(tester, 'entity-page-reverse-$tag');
    }, skip: dir == null);

    testWidgets('reverse list sheet, $tag', (tester) async {
      await entityPage(tester, brightness);
      await tester.tap(find.textContaining('People (Organization)'));
      await tester.pumpAndSettle();
      await save(tester, 'reverse-list-sheet-$tag');
    }, skip: dir == null);
  }
}
