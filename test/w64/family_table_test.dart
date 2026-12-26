// frame: w64_family_table
//
// The people of a family tree as a table, and its slice in the tree. With
// RENDER_DIR set it also saves PNGs with real fonts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/family_table.dart';
import 'package:anthorum/widgets/family_tree_view.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// (id, name, born, parents, spouse). A made-up family.
const _people = [
  ('may', 'Hart May', '1931', <String>[], null),
  ('rose', 'Hart Rose', '1955', ['may'], 'bob'),
  ('bob', 'Hart Bob', '1953', <String>[], null),
  ('john', 'Reed John', '1950', <String>[], 'jane'),
  ('jane', 'Reed Jane', '', <String>[], null),
  ('ann', 'Reed Ann', '1982', ['rose', 'bob'], 'tom'),
  ('tom', 'Reed Tom', '1980', ['john', 'jane'], null),
  ('kate', 'Reed Kate', '1978', ['john', 'jane'], null),
  ('lily', 'Reed Lily', '2010', ['ann', 'tom'], null),
];

void main() {
  final renderDir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();
  late Directory dir;
  late LocalVaultStorage storage;
  final notes = [
    for (final p in _people)
      NoteRef(
        id: p.$1,
        path: 'people/${p.$1}.typ',
        title: p.$2,
        kind: 'person',
        outgoingLinks: const [],
        properties: {
          if (p.$3.isNotEmpty) 'born': p.$3,
          if (p.$4.isNotEmpty)
            'parents': p.$4.map((id) => '[[$id]]').join(', '),
          if (p.$5 case final spouse?) 'spouse': '[[$spouse]]',
        },
      ),
  ];
  final index = VaultIndex(
    notesByPath: {for (final n in notes) n.path: n},
    backlinksByTarget: const {},
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('family-table');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  Future<void> settle(WidgetTester tester, bool Function() ready) async {
    await settleUntil(tester, ready, pump: const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
  }

  bool shows(Finder finder) => finder.evaluate().isNotEmpty;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    required bool Function() ready,
    Brightness brightness = Brightness.light,
    Size size = const Size(360, 776),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (renderDir != null) {
      await tester.runAsync(() async {
        final cache =
            '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
        Future<ByteData> bytes(String name) async =>
            ByteData.sublistView(File('$cache/$name').readAsBytesSync());
        await (FontLoader('Roboto')
              ..addFont(bytes('Roboto-Regular.ttf'))
              ..addFont(bytes('Roboto-Medium.ttf')))
            .load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(bytes('MaterialIcons-Regular.otf'))).load();
      });
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: anthorumTheme(brightness),
          home: home,
        ),
      ),
    );
    await settle(tester, ready);
  }

  Future<void> save(WidgetTester tester, String name) async {
    if (renderDir == null) return;
    await tester.runAsync(() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(renderDir).createSync(recursive: true);
      File('$renderDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  FamilyView view(WidgetTester tester) =>
      tester.widget<FamilyToolbar>(find.byType(FamilyToolbar)).view;

  testWidgets('a slice made in the table fades the others in the tree', (
    tester,
  ) async {
    final board = (await tester.runAsync(
      () => createFamilyTreeBoard(
        FamilyTreeHost(storage: storage, index: index, onOpenBoard: (_, _) {}),
        notes.firstWhere((n) => n.id == 'ann'),
      ),
    ))!;
    final opened = <String>[];
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => Whiteboard(
                board: board,
                storage: storage,
                index: index,
                onOpenPath: opened.add,
              ),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
      size: const Size(1100, 800),
      ready: () => shows(find.text('Open')),
    );
    await tester.tap(find.text('Open'));
    await settle(tester, () => shows(find.byKey(const Key('family-table'))));
    expect(view(tester).only, isNull);

    await tester.tap(find.byKey(const Key('family-table')));
    await settle(tester, () => shows(find.text(' · 9')));
    expect(find.text(' · 9'), findsOneWidget);
    final page = tester.widget<FamilyTablePage>(find.byType(FamilyTablePage));
    page.controller.setView(
      const DatabaseView(
        id: 'all',
        name: 'All',
        filter: FilterCondition(FamilyField.generation, FilterOp.anyOf, [
          'Parents',
        ]),
      ),
    );
    await settle(tester, () => shows(find.text(' · 4 of 9')));
    expect(find.text(' · 4 of 9'), findsOneWidget);
    await save(tester, 'family_table_wide');
    await tester.tap(find.byType(BackButton).last);
    await settle(tester, () => shows(find.text('4 people')));

    expect(view(tester).only, {'rose', 'bob', 'john', 'jane'});
    expect(find.text('4 people'), findsOneWidget);
    double opacity(String id) => tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byKey(ValueKey('board-card-$id')),
            matching: find.byType(Opacity),
          ),
        )
        .followedBy(
          tester.widgetList<Opacity>(
            find.ancestor(
              of: find.byKey(ValueKey('board-card-$id')),
              matching: find.byType(Opacity),
            ),
          ),
        )
        .fold(1, (a, o) => a * o.opacity);
    expect(opacity('lily'), lessThan(1));
    expect(opacity('rose'), 1);
    await save(tester, 'family_table_slice');

    // The table keeps the slice, and the chip's x shows everyone again.
    await tester.tap(find.text('4 people'));
    await settle(tester, () => shows(find.text(' · 4 of 9')));
    expect(find.text(' · 4 of 9'), findsOneWidget);
    await tester.tap(find.byType(BackButton).last);
    await settle(tester, () => !shows(find.byType(FamilyTablePage)));
    await tester.tap(find.byTooltip('Show everyone'));
    await settle(tester, () => view(tester).only == null);
    expect(view(tester).only, isNull);
    expect(opacity('lily'), 1);
    expect(opened, isEmpty);
  });

  for (final brightness in Brightness.values) {
    testWidgets('w64_family_table ${brightness.name}: by generation', (
      tester,
    ) async {
      final store = DatabaseViewStore(storage, 'family-ann');
      await tester.runAsync(
        () => store.save(
          DatabaseViews([
            const DatabaseView(id: 'all', name: 'All'),
            const DatabaseView(id: 'reed', name: 'Reed side'),
          ]),
        ),
      );
      final data = familyOf('ann', notes);
      final controller = DatabaseController(
        FamilyTableSource(
          familyTable(data, 'ann', notes, title: 'Reed Ann family tree'),
        ),
      );
      addTearDown(controller.dispose);
      await controller.load();
      controller.setView(
        const DatabaseView(
          id: 'all',
          name: 'All',
          sort: [SortKey(FamilyField.born)],
          group: FamilyField.generation,
        ),
      );
      await pump(
        tester,
        FamilyTablePage(
          title: 'Reed Ann family tree',
          controller: controller,
          store: store,
          pictureOf: (row) => const CircleAvatar(
            radius: 16,
            child: Icon(Icons.person_outline, size: kIconSmall),
          ),
        ),
        brightness: brightness,
        ready: () => shows(find.textContaining('Grandparents')),
      );
      expect(find.textContaining('Grandparents'), findsWidgets);
      await save(tester, 'family_table_${brightness.name}');
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/w64_family_table_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
