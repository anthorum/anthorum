// frame: w64_family_tree_right
// frame: w64_family_tree_years
// frame: w64_family_tree_focus
// frame: w64_family_filters
// frame: w64_family_card_menu
// frame: w64_family_path
// frame: w64_family_life_lines
//
// The family tree's views (FV.2) on a phone, from a made-up family: oldest
// on the left, by birth year, focus on one person (hourglass), the filter
// sheet, the long-press menu and "How are we related?". With RENDER_DIR set
// it also saves PNGs and the card rects (for the frames, see
// design/figcraft/family_frames.py):
//
//   RENDER_DIR=/tmp/render flutter test test/family/family_tree_views_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_family_tree/src/family_trees.dart';
import 'package:anthorum_family_tree/src/family_tree_view.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../design/support/frame_digest.dart';
import '../design/support/frame_spec.dart';
import '../design/support/screen_compare.dart';
import '../support/material_fonts.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

const _partners = {
  'kate': [
    '[[max|Max Moss]] married 2008, divorced 2015',
    '[[leo|Leo Park]] married 2018',
  ],
};

/// (id, name, born, parents, spouse)
const _people = [
  ('may', 'Hart May', '1931', <String>[], null),
  ('rose', 'Hart Rose', '1956', ['may'], 'bob'),
  ('bob', 'Hart Bob', '1954', <String>[], 'rose'),
  ('paul', 'Hart Paul', '1959', ['may'], 'iris'),
  ('iris', 'Hart Iris', '1961', <String>[], 'paul'),
  ('john', 'Reed John', '1950', <String>[], 'jane'),
  ('jane', 'Reed Jane', '1952', <String>[], 'john'),
  ('ann', 'Reed Ann', '1982', ['rose', 'bob'], 'tom'),
  ('tom', 'Reed Tom', '1980', ['john', 'jane'], 'ann'),
  ('kate', 'Park Kate', '1984', ['john', 'jane'], null),
  ('max', 'Moss Max', '1983', <String>[], null),
  ('lily', 'Moss Lily', '2010', ['kate', 'max'], null),
  ('leo', 'Park Leo', '', <String>[], null),
  ('mia', 'Park Mia', '2019', ['kate', 'leo'], null),
  ('sam', 'Hart Sam', '1988', ['paul', 'iris'], null),
  ('gus', 'Hart Gus', '1991', ['paul', 'iris'], null),
];

String _link(String id) =>
    '[[$id|${_people.firstWhere((p) => p.$1 == id).$2}]]';

NoteRef _note((String, String, String, List<String>, String?) p) => NoteRef(
  id: p.$1,
  path: 'people/${p.$1}.typ',
  title: p.$2,
  kind: 'person',
  outgoingLinks: const [],
  tags: p.$1 == 'leo' ? const [familyUnsureTag] : const [],
  properties: {
    if (p.$3.isNotEmpty) 'born': p.$3,
    if (p.$4.isNotEmpty) 'parents': p.$4.map(_link).join(', '),
    if (p.$5 case final spouse?) 'spouse': _link(spouse),
    'partners': ?_partners[p.$1],
  },
);

Map<String, Object?> _entry(String frame) =>
    (((jsonDecode(File('design/screens.json').readAsStringSync())
                    as Map)['frames']
                as Map)[frame]
            as Map)
        .cast<String, Object?>();

Set<String> _list(String frame, String key) =>
    ((_entry(frame)[key] as List?) ?? const []).cast<String>().toSet();

void main() {
  final renderDir = Platform.environment['RENDER_DIR'];
  late Directory dir;
  late LocalVaultStorage storage;
  late VaultIndex index;
  final shot = GlobalKey();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('family-views');
    storage = LocalVaultStorage(dir);
    Directory('${dir.path}/people').createSync();
    for (final p in _people) {
      File('${dir.path}/people/${p.$1}.typ').writeAsStringSync(
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "${p.$1}", title: "${p.$2}", kind: "person")\n\n'
        'Born ${p.$3}\n',
      );
    }
    final notes = [for (final p in _people) _note(p)];
    index = VaultIndex(
      notesByPath: {for (final n in notes) n.path: n},
      backlinksByTarget: const {},
    );
  });
  tearDown(() => deleteTempDir(dir));

  Future<Board> draw(WidgetTester tester) async => (await tester.runAsync(
    () => createFamilyTreeBoard(
      storage,
      index.notes,
      index.notes.firstWhere((n) => n.id == 'ann'),
    ),
  ))!;

  // Waits for [done] (real file I/O), then moves the fake clock over the
  // animations and the save debounce.
  Future<void> settle(WidgetTester tester, [bool Function()? done]) async {
    await tester.pump();
    if (done != null) {
      await settleUntil(tester, done, pump: const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
  }

  /// 1x1 PNG.
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );
  Future<String?> addPicture(NoteRef person) async {
    expect(person.id, 'kate');
    Directory('${dir.path}/assets/people').createSync(recursive: true);
    File('${dir.path}/assets/people/kate.png').writeAsBytesSync(png);
    return 'assets/people/kate.png';
  }

  Future<void> open(WidgetTester tester, Brightness brightness) async {
    final board = await draw(tester);
    if (renderDir != null) await tester.runAsync(loadMaterialFonts);
    tester.view.physicalSize = const Size(360, 776);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: anthorumTheme(brightness),
          home: Whiteboard(
            board: board,
            storage: storage,
            index: index,
            onAddPicture: addPicture,
          ),
        ),
      ),
    );
    // The board has read its file's hash: a change of view now saves.
    await settle(
      tester,
      () =>
          (tester.state(find.byType(Whiteboard)) as dynamic).fileExists == true,
    );
  }

  Future<void> wholeTree(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Whole tree'));
    await settle(tester);
  }

  /// Picks [key] in the toolbar's layout menu.
  Future<void> layout(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(const Key('family-layout')));
    await settle(tester);
    await tester.tap(find.byKey(Key(key)));
    await settle(tester);
  }

  Board shown(WidgetTester tester) {
    final state = tester.state(find.byType(Whiteboard));
    return (state as dynamic).board as Board;
  }

  Future<void> saveScreen(WidgetTester tester, String name) async {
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

  Future<void> save(WidgetTester tester, String name) async {
    if (renderDir == null) return;
    await saveScreen(tester, name);
    // With what the cards say beyond the saved board.
    final board =
        (tester.state(find.byType(Whiteboard)) as dynamic).shownBoard as Board;
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    final m = viewer.transformationController!.value;
    final canvas = tester.getRect(find.byType(InteractiveViewer));
    File('$renderDir/$name.json').writeAsStringSync(
      jsonEncode({
        'board': board.toJson(),
        'titles': {for (final p in _people) p.$1: p.$2},
        'zoom': m.storage[0],
        'tx': m.storage[12] + 50000 * m.storage[0] + canvas.left,
        'ty': m.storage[13] + 50000 * m.storage[0] + canvas.top,
        'canvas': [canvas.left, canvas.top, canvas.width, canvas.height],
      }),
    );
  }

  void compare(WidgetTester tester, String frame, Brightness brightness) {
    final result = compareScreen(
      tester,
      frameDigest(frameSpec(frame, brightness)),
      brightness: brightness,
      knownDrift: _list(frame, 'knownDrift'),
      unordered: _list(frame, 'unordered'),
    );
    expect(result.ok, isTrue, reason: result.toString());
  }

  Rect card(WidgetTester tester, String id) =>
      tester.getRect(find.byKey(ValueKey('board-card-$id')));

  Future<void> zoomTo(WidgetTester tester, double zoom, Offset scene) async {
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    viewer.transformationController!.value = Matrix4.identity()
      ..translateByDouble(
        -(scene.dx + 50000) * zoom,
        -(scene.dy + 50000) * zoom,
        0,
        1,
      )
      ..scaleByDouble(zoom, zoom, zoom, 1);
    await settle(tester);
  }

  testWidgets('a drawn view is never saved; the default view comes back', (
    tester,
  ) async {
    await open(tester, Brightness.light);
    await wholeTree(tester);
    // Neither the whole tree's zoom nor a drawn view changes the file.
    final path = boardPath('family-ann');
    final before = (await tester.runAsync(() => storage.readText(path)))!;
    await layout(tester, 'family-layout-right');
    // Nothing must be saved, so there is no state to wait for: give a wrong
    // save its file steps and time.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 700)),
    );
    expect(await tester.runAsync(() => storage.readText(path)), before);
    // A drawn view is read only: a tapped line has no arrow bar.
    void tapLine() => tester
        .widget<GestureDetector>(
          find
              .byWidgetPredicate(
                (w) =>
                    w is GestureDetector &&
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith('edge-'),
              )
              .first,
        )
        .onTap!();
    tapLine();
    await settle(tester);
    expect(find.byKey(const ValueKey('edge-bar')), findsNothing);
    await layout(tester, 'family-layout-down');
    expect(card(tester, 'may').top, lessThan(card(tester, 'ann').top));
    tapLine();
    await settle(tester);
    expect(find.byKey(const ValueKey('edge-bar')), findsOneWidget);
  });

  testWidgets('a drawn view takes nothing that would be gone with it', (
    tester,
  ) async {
    await open(tester, Brightness.light);
    await wholeTree(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    await layout(tester, 'family-layout-right');
    final drawn = shown(tester);
    await state.add('Text');
    await settle(tester);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.textContaining("can't be changed"), findsOneWidget);
    state.addFrame();
    state.addCard('text', text: 'Lost?');
    await settle(tester);
    expect(shown(tester), same(drawn));

    // What was changed on the tree just before another view is saved, and is
    // the tree, not that view.
    await layout(tester, 'family-layout-down');
    state.addCard('text', text: 'Kept');
    final tree = shown(tester);
    state.show(() => drawn);
    await settleUntil(
      tester,
      () => File(
        '${dir.path}/${boardPath('family-ann')}',
      ).readAsStringSync().contains('Kept'),
    );
    final saved = parseBoard(
      File('${dir.path}/${boardPath('family-ann')}').readAsStringSync(),
    );
    expect(saved.cards, hasLength(tree.cards.length));
    expect(saved.cards.first.x, tree.cards.first.x);
  });

  testWidgets('an Undo while a view is open goes to the tree', (tester) async {
    await open(tester, Brightness.light);
    await wholeTree(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    await layout(tester, 'family-layout-right');
    final view = shown(tester);
    // What an Undo button of the tree asks for, tapped here.
    state.changeLater((Board now) {
      return Board.fromJson({...now.toJson(), 'title': 'Put back'});
    });
    await settleUntil(
      tester,
      () => File(
        '${dir.path}/${boardPath('family-ann')}',
      ).readAsStringSync().contains('Put back'),
    );
    expect(shown(tester), same(view));
    expect(find.textContaining('Undone'), findsOneWidget);
  });

  testWidgets('a sync of the tree while a view is open is not undone', (
    tester,
  ) async {
    await open(tester, Brightness.light);
    await wholeTree(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    final file = File('${dir.path}/${boardPath('family-ann')}');
    final other = parseBoard(file.readAsStringSync());
    await tester.runAsync(
      () => writeBoard(
        LocalVaultStorage(dir),
        Board.fromJson({...other.toJson(), 'title': 'From the computer'}),
      ),
    );
    state.addCard('text', text: 'Mine');
    await layout(tester, 'family-layout-right');
    final view = shown(tester);
    await settleUntil(
      tester,
      () => find
          .textContaining('changed on another device')
          .evaluate()
          .isNotEmpty,
    );
    // The view stays on screen, and the tree under it is the other device's.
    expect(shown(tester), same(view));
    await layout(tester, 'family-layout-down');
    expect(shown(tester).title, 'From the computer');
    state.addCard('text', text: 'Later');
    await settleUntil(tester, () => file.readAsStringSync().contains('Later'));
    expect(file.readAsStringSync(), contains('From the computer'));
    expect(file.readAsStringSync(), isNot(contains('Mine')));
  });

  testWidgets('tree lines are read by people\'s names, never by helper ids', (
    tester,
  ) async {
    // persona roles 2026-12-16: "Link from u:paul-moreau+rosa-moreau to …:bar"
    final semantics = tester.ensureSemantics();
    await open(tester, Brightness.light);
    await wholeTree(tester);
    expect(find.bySemanticsLabel(RegExp(r'u:|:bar')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^Line to ')), findsWidgets);
    semantics.dispose();
  });

  testWidgets('Add picture in the long-press menu puts the face on the card', (
    tester,
  ) async {
    await open(tester, Brightness.light);
    await wholeTree(tester);
    final kate = shown(tester).cards.singleWhere((c) => c.id == 'kate');
    await zoomTo(tester, 0.8, Offset(kate.x - 100.0, kate.y - 200.0));
    final face = find.byKey(const ValueKey('person-picture-kate'));
    expect(face, findsNothing);
    await tester.longPress(find.byKey(const ValueKey('board-card-kate')));
    await settle(tester);
    await tester.tap(find.text('Add picture'));
    final avatar = find.descendant(
      of: face,
      matching: find.byType(CircleAvatar),
    );
    await settle(
      tester,
      () =>
          avatar.evaluate().isNotEmpty &&
          tester.widget<CircleAvatar>(avatar).foregroundImage != null,
    );
    expect(
      tester
          .widget<CircleAvatar>(
            find.descendant(of: face, matching: find.byType(CircleAvatar)),
          )
          .foregroundImage,
      isNotNull,
    );
    expect(find.text('Park Kate'), findsOneWidget);
    await tester.longPress(find.byKey(const ValueKey('board-card-kate')));
    await settle(tester);
    expect(find.text('Change picture'), findsOneWidget);
  });

  /// Made-up names, sex, death and adoption on top of the shared family.
  void addCardFacts() {
    const facts = <String, Map<String, Object>>{
      'may': {'died': '2009', 'sex': 'female'},
      'ann': {
        'sex': 'female',
        'names': ['Vale Ann, born', 'Reed Ann, married 2004'],
      },
      'sam': {
        'adoptive_parents': '[[rose|Hart Rose]] adopted 1993',
        'sex': 'male',
      },
    };
    final notes = [
      for (final n in index.notes)
        NoteRef(
          id: n.id,
          path: n.path,
          title: n.title,
          kind: n.kind,
          outgoingLinks: const [],
          tags: n.tags,
          properties: {...n.properties, ...?facts[n.id]},
        ),
    ];
    index = VaultIndex(
      notesByPath: {for (final n in notes) n.path: n},
      backlinksByTarget: const {},
    );
  }

  /// Opens the tree of [addCardFacts] near [id]'s card.
  Future<void> openAt(WidgetTester tester, String id) async {
    // Only a tree that opened on one person has the chip to leave.
    if (find.byTooltip('Whole tree').evaluate().isNotEmpty) {
      await wholeTree(tester);
    }
    final c = shown(tester).cards.singleWhere((c) => c.id == id);
    await zoomTo(tester, 0.8, Offset(c.x - 100.0, c.y - 200.0));
  }

  testWidgets('cards show the birth name, years, sex and adoption', (
    tester,
  ) async {
    addCardFacts();
    await open(tester, Brightness.light);
    await openAt(tester, 'ann');
    // "Reed Ann" is surname first, so the whole birth name shows.
    expect(find.text('born Vale Ann'), findsOneWidget);
    expect(find.text('* 1982'), findsOneWidget);
    expect(find.byKey(const ValueKey('card-mark-ann')), findsOneWidget);
    await openAt(tester, 'sam');
    expect(find.byKey(const ValueKey('card-frame-sam')), findsOneWidget);
    await openAt(tester, 'may');
    expect(find.text('* 1931  † 2009'), findsOneWidget);

    // Switched off in Filters: no badge, and kept for the next time.
    await tester.tap(find.byKey(const Key('family-filters')));
    await settle(tester);
    for (final part in ['dates', 'birthName', 'symbols']) {
      final chip = find.byKey(ValueKey('family-cards-$part'));
      await tester.ensureVisible(chip);
      await settle(tester);
      await tester.tap(chip);
      await settle(tester);
    }
    expect(find.byKey(const Key('family-filters-reset')), findsNothing);
    expect(find.text('* 1931  † 2009'), findsNothing);
    expect(find.byKey(const ValueKey('card-mark-may')), findsNothing);
  });

  testWidgets('parts hidden on this device stay hidden', (tester) async {
    addCardFacts();
    final board = await draw(tester);
    final kept = <String, String>{};
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Whiteboard(
          board: board,
          storage: storage,
          index: index,
          prefs: const {'family.cards.hidden': 'symbols'},
          onPrefs: kept.addAll,
        ),
      ),
    );
    await settle(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    final ann = (state.shownBoard as Board).cards.singleWhere(
      (c) => c.id == 'ann',
    );
    expect(ann.extra.containsKey('sex'), isFalse);
    expect(ann.extra['lines'], ['born Vale Ann', '* 1982']);
    await tester.tap(find.byKey(const Key('family-filters')));
    await settle(tester);
    for (final part in ['symbols', 'dates', 'birthName']) {
      final chip = find.byKey(ValueKey('family-cards-$part'));
      await tester.ensureVisible(chip);
      await settle(tester);
      await tester.tap(chip);
      await settle(tester);
    }
    expect(kept, {'family.cards.hidden': 'dates,birthName'});
  });

  testWidgets('large text never overflows a card', (tester) async {
    addCardFacts();
    tester.platformDispatcher.textScaleFactorTestValue = 2.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, Brightness.light);
    // The tree opens around Ann, her great-grandmother's card included.
    final may = shown(tester).cards.singleWhere((c) => c.id == 'may');
    await zoomTo(tester, 0.8, Offset(may.x - 100.0, may.y - 200.0));
    expect(find.byKey(const ValueKey('board-card-may')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('couple and adoption lines say what happened, on screen and paper', () {
    addCardFacts();
    final data = familyOf('ann', index.notes);
    final drawn = familyBoard(
      data.people,
      extras: data.extras,
      direction: FamilyDirection.right,
      bornYears: familyBornYears(data),
    );
    final shown = familyDecorated(drawn, data);
    final couple = shown.edges.singleWhere((e) => e.id == 'e:u:kate+max');
    expect((couple.extra['sign'], couple.label), ('divorced', '2008–2015'));
    BoardCard sam0(Board b) => b.cards.singleWhere((c) => c.id == 'sam');
    expect(sam0(shown).extra['lines'], ['* 1988  adopted 1993']);
    final print = boardDiagramData(shown, titleOf: (id) => id);
    expect(print['guides'], isNotEmpty);
    final sam = (print['nodes'] as List).cast<Map>().singleWhere(
      (n) => n['id'] == 'sam',
    );
    expect((sam['adopted'], sam['sex']), (true, 'male'));
    // Never written into the saved tree.
    expect(sam0(drawn).extra['lines'], isNull);
  });

  testWidgets('year lines and a ruler that stays on screen', (tester) async {
    await open(tester, Brightness.light);
    await wholeTree(tester);
    expect(find.byKey(const Key('family-year-lines')), findsNothing);
    await layout(tester, 'family-years');
    // Oldest at the top: the ruler runs down the left edge.
    final view = tester.getRect(find.byType(InteractiveViewer));
    var ruler = tester.getRect(find.byKey(const Key('family-year-ruler')));
    expect((ruler.left, ruler.height), (view.left, view.height));
    expect(find.byKey(const Key('family-year-lines')), findsOneWidget);
    await layout(tester, 'family-layout-right');
    ruler = tester.getRect(find.byKey(const Key('family-year-ruler')));
    expect((ruler.top, ruler.width), (view.top, view.width));
    // Zoomed out, the step grows so labels keep their room.
    final ann = shown(tester).cards.singleWhere((c) => c.id == 'ann');
    await zoomTo(tester, 0.2, Offset(ann.x - 600.0, ann.y - 400.0));
    expect(find.byKey(const ValueKey('board-year-1950')), findsOneWidget);
    expect(find.byKey(const ValueKey('board-year-1960')), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'w64_family_tree_right ${brightness.name}: oldest on the left',
      (tester) async {
        await open(tester, brightness);
        await wholeTree(tester);
        await layout(tester, 'family-layout-right');
        await save(tester, 'family_tree_right_${brightness.name}');
        expect(card(tester, 'may').left, lessThan(card(tester, 'rose').left));
        expect(card(tester, 'rose').left, lessThan(card(tester, 'ann').left));
        expect(card(tester, 'ann').left, lessThan(card(tester, 'lily').left));
        expect(card(tester, 'ann').left, card(tester, 'tom').left);
        final view = tester.getRect(find.byType(InteractiveViewer));
        for (final id in ['may', 'gus', 'mia']) {
          expect(view.contains(card(tester, id).center), isTrue, reason: id);
        }
        compare(tester, 'w64_family_tree_right', brightness);
      },
    );

    testWidgets(
      'w64_family_tree_years ${brightness.name}: by birth year, with a ruler',
      (tester) async {
        await open(tester, brightness);
        await wholeTree(tester);
        await layout(tester, 'family-layout-right');
        await layout(tester, 'family-years');
        final b = shown(tester);
        BoardCard c(String id) => b.cards.singleWhere((x) => x.id == id);
        // Sam (1988) before Gus (1991); Lily (2010) before Mia (2019).
        expect(c('sam').x, lessThan(c('gus').x));
        expect(c('lily').x, lessThan(c('mia').x));
        await zoomTo(
          tester,
          0.5,
          Offset(c('ann').x - 260.0, c('ann').y - 360.0),
        );
        await save(tester, 'family_tree_years_${brightness.name}');
        expect(find.byKey(const ValueKey('board-year-1980')), findsOneWidget);
        expect(find.text('Reed Ann'), findsOneWidget);
        // At this zoom 10 years are under 56 px apart: the ruler counts in
        // twenties.
        compare(tester, 'w64_family_tree_years', brightness);
      },
    );

    testWidgets('w64_family_life_lines ${brightness.name}: a bar per life', (
      tester,
    ) async {
      addCardFacts();
      await open(tester, brightness);
      await wholeTree(tester);
      await layout(tester, 'family-life-lines');
      // The name on Ann's bar changes when she marries.
      expect(find.byKey(const ValueKey('life-segment-ann-1')), findsOneWidget);
      await saveScreen(tester, 'family_life_lines_${brightness.name}');
      if (renderDir != null) {
        final parts = <Map<String, Object?>>[];
        for (final e
            in find
                .byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith(
                        'life-segment-',
                      ),
                )
                .evaluate()) {
          final finder = find.byWidget(e.widget);
          final r = tester.getRect(finder);
          final words = find.descendant(
            of: finder,
            matching: find.byType(Text),
          );
          final id = (e.widget.key! as ValueKey<String>).value.split('-')[2];
          parts.add({
            'name': _people.firstWhere((p) => p.$1 == id).$2,
            'rect': [r.left, r.top, r.width, r.height],
            if (words.evaluate().isNotEmpty)
              'text': tester.widget<Text>(words.first).data,
            'color':
                '#${(e.widget as ColoredBox).color.toARGB32().toRadixString(16).substring(2)}',
          });
        }
        File(
          '$renderDir/family_life_lines_${brightness.name}.json',
        ).writeAsStringSync(jsonEncode(parts));
      }
      compare(tester, 'w64_family_life_lines', brightness);
    });

    testWidgets(
      'w64_family_tree_focus ${brightness.name}: an hourglass around one person',
      (tester) async {
        await open(tester, brightness);
        // The tree is too big to read when fitted: it opens on its own person.
        final viewer = tester.widget<InteractiveViewer>(
          find.byType(InteractiveViewer),
        );
        expect(
          viewer.transformationController!.value.getMaxScaleOnAxis(),
          greaterThanOrEqualTo(0.69),
        );
        expect(
          tester
              .getRect(find.byType(InteractiveViewer))
              .contains(card(tester, 'ann').center),
          isTrue,
        );
        expect(find.byKey(const Key('family-back')), findsNothing);
        await save(tester, 'family_tree_focus_${brightness.name}');
        compare(tester, 'w64_family_tree_focus', brightness);
        await wholeTree(tester);
        expect(
          shown(tester).cards.where((c) => c.type == 'person'),
          hasLength(_people.length),
        );
        await tester.tap(find.byKey(const Key('family-home')));
        await settle(tester);
        // both are in view without a scroll of the row (PT.10)
        expect(
          find.byKey(const Key('family-down')).hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('family-up')));
        await settle(tester);
        await tester.tap(find.text('1 generation up'));
        await settle(tester);
        final ids = shown(
          tester,
        ).cards.where((c) => c.type == 'person').map((c) => c.id).toSet();
        // Ann, Tom, her parents; Tom's parents are not Ann's ancestors.
        expect(ids, {'ann', 'tom', 'rose', 'bob'});
        expect(
          shown(tester).cards.singleWhere((c) => c.id == 'ann').extra['focus'],
          isTrue,
        );
        expect(find.byKey(const Key('family-focus')), findsOneWidget);
        expect(find.byKey(const Key('family-back')), findsOneWidget);
      },
    );

    testWidgets(
      'w64_family_filters ${brightness.name}: side, surname, unsure, years',
      (tester) async {
        await open(tester, brightness);
        await wholeTree(tester);
        await tester.tap(find.byKey(const Key('family-filters')));
        await settle(tester);
        expect(find.text('Filters'), findsOneWidget);
        await tester.tap(
          find.byKey(ValueKey('family-surname-${familySurnameKey('Hart')}')),
        );
        await settle(tester);
        await save(tester, 'family_filters_${brightness.name}');
        compare(tester, 'w64_family_filters', brightness);
        // Not a Hart: faded in place.
        final b = shown(tester);
        expect(
          b.cards.singleWhere((c) => c.id == 'tom').extra['faded'],
          isTrue,
        );
        expect(
          b.cards.singleWhere((c) => c.id == 'rose').extra.containsKey('faded'),
          isFalse,
        );
      },
    );

    testWidgets('w64_family_card_menu ${brightness.name}: long-press a card', (
      tester,
    ) async {
      await open(tester, brightness);
      await wholeTree(tester);
      await zoomTo(tester, 0.8, const Offset(500, 100));
      final b = shown(tester);
      final kate = b.cards.singleWhere((c) => c.id == 'kate');
      await zoomTo(tester, 0.8, Offset(kate.x - 100.0, kate.y - 200.0));
      await tester.longPress(find.byKey(const ValueKey('board-card-kate')));
      await settle(tester);
      expect(find.byKey(const Key('family-menu-focus')), findsOneWidget);
      await save(tester, 'family_card_menu_${brightness.name}');
      compare(tester, 'w64_family_card_menu', brightness);
    });

    testWidgets(
      'w64_family_path ${brightness.name}: how Kate is related to Ann',
      (tester) async {
        await open(tester, brightness);
        await wholeTree(tester);
        final kate = shown(tester).cards.singleWhere((c) => c.id == 'kate');
        await zoomTo(tester, 0.8, Offset(kate.x - 100.0, kate.y - 200.0));
        await tester.longPress(find.byKey(const ValueKey('board-card-kate')));
        await settle(tester);
        await tester.tap(find.byKey(const Key('family-menu-path')));
        await settle(tester);
        expect(find.text('How are we related?'), findsOneWidget);
        expect(find.text('Partner of Reed Ann'), findsOneWidget);
        expect(find.text('Child of Reed Jane'), findsOneWidget);
        await save(tester, 'family_path_${brightness.name}');
        compare(tester, 'w64_family_path', brightness);
        final b = shown(tester);
        expect(
          b.cards.singleWhere((c) => c.id == 'may').extra['faded'],
          isTrue,
        );
        expect(
          b.cards.singleWhere((c) => c.id == 'jane').extra.containsKey('faded'),
          isFalse,
        );
      },
    );
  }

  testWidgets('life lines open from the toolbar and follow the focus', (
    tester,
  ) async {
    await open(tester, Brightness.light);
    await wholeTree(tester);
    final before = shown(tester).toJson();
    await layout(tester, 'family-life-lines');
    expect(find.byKey(const ValueKey('life-bar-gus')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('life-name-ann')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('family-menu-focus')));
    await settle(tester);
    expect(find.byKey(const ValueKey('life-bar-ann')), findsOneWidget);
    expect(find.byKey(const ValueKey('life-bar-gus')), findsNothing);
    await wholeTree(tester);
    await layout(tester, 'family-layout-down');
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(shown(tester).toJson(), before);
  });

  // A wide window with every kind of name and link, only to look at.
  for (final (name, pick) in [
    ('family_wide_years', 'family-years'),
    ('family_wide_life_lines', 'family-life-lines'),
  ]) {
    testWidgets('$name has no overflow on a wide window', (tester) async {
      addCardFacts();
      await open(tester, Brightness.light);
      await wholeTree(tester);
      tester.view.physicalSize = const Size(1280, 900);
      await layout(tester, 'family-layout-right');
      await layout(tester, pick);
      expect(tester.takeException(), isNull);
      await saveScreen(tester, name);
    });
  }

  testWidgets('a half-brother of a parent is named on the path', (t) async {
    NoteRef person(String id, Map<String, Object?> properties) => NoteRef(
      id: id,
      path: 'people/$id.typ',
      title: id,
      kind: 'person',
      outgoingLinks: const [],
      properties: properties,
    );
    final data = familyOf('Kid', [
      person('Kid', {'parents': '[[Dad]]'}),
      person('Dad', {'parents': '[[Gran]], [[Second]]'}),
      person('Gran', {}),
      person('First', {}),
      person('Second', {}),
      person('Uncle', {'parents': '[[Gran]], [[First]]', 'sex': 'male'}),
    ]);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showFamilyPath(
              context,
              from: 'Kid',
              path: familyPath(data, 'Kid', 'Uncle'),
              titleOf: (id) => id,
              data: data,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.text('Child of Gran\nHalf-brother of Dad'), findsOneWidget);
  });
}
