// frame: w64_family_tree_board
// frame: w64_family_tree_board_zoom
//
// The family tree board as it opens on a phone (fitted) and zoomed in, from a
// made-up family. With RENDER_DIR set it also saves PNGs with real fonts and
// the card and line rects (for the frames):
//
//   RENDER_DIR=/tmp/render flutter test test/w64/family_tree_board_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// (id, name, first body line, parents, spouse)
/// Partnerships beyond `spouse`: Kate divorced Max and married Leo.
const _partners = {
  'kate': ['[[max|Max Moss]] married 2008, divorced 2015', '[[leo|Leo Park]] married 2018'],
};

const _people = [
  ('may', 'May Hart', 'Grandmother of Ann', <String>[], null),
  ('rose', 'Rose Hart', 'Mother of Ann', ['may'], 'bob'),
  ('bob', 'Bob Hart', 'Father of Ann', <String>[], 'rose'),
  ('paul', 'Paul Hart', 'Brother of Rose', ['may'], 'iris'),
  ('iris', 'Iris Hart', 'Wife of Paul', <String>[], 'paul'),
  ('john', 'John Reed', 'Father of Tom and Kate', <String>[], 'jane'),
  ('jane', 'Jane Reed', 'Mother of Tom and Kate', <String>[], 'john'),
  ('ann', 'Ann Reed', '- #tylog.ref-note("lsq-1f2e")[Card]', ['rose', 'bob'], 'tom'),
  ('tom', 'Tom Reed', 'Husband of Ann', ['john', 'jane'], 'ann'),
  ('kate', 'Kate Park', 'Sister of Tom', ['john', 'jane'], null),
  ('max', 'Max Moss', 'Ex-husband of Kate', <String>[], null),
  ('lily', 'Lily Moss', 'Daughter of Kate and Max', ['kate', 'max'], null),
  ('leo', 'Leo Park', 'Second husband of Kate', <String>[], null),
  ('mia', 'Mia Park', 'Daughter of Kate and Leo', ['kate', 'leo'], null),
  ('sam', 'Sam Hart', 'Son of Paul and Iris', ['paul', 'iris'], null),
  ('gus', 'Gus Hart', 'Son of Paul and Iris', ['paul', 'iris'], null),
];

String _link(String id) => '[[$id|${_people.firstWhere((p) => p.$1 == id).$2}]]';

NoteRef _note((String, String, String, List<String>, String?) p) => NoteRef(
  id: p.$1,
  path: 'people/${p.$1}.typ',
  title: p.$2,
  kind: 'person',
  outgoingLinks: const [],
  properties: {
    if (p.$4.isNotEmpty) 'parents': p.$4.map(_link).join(', '),
    if (p.$5 case final spouse?) 'spouse': _link(spouse),
    'partners': ?_partners[p.$1],
  },
);

Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(File('design/figcraft/specs/${frame}_${brightness.name}.json').readAsStringSync()) as Map)
        .cast<String, Object?>();

Set<String> _drift(String frame) =>
    ((((jsonDecode(File('design/screens.json').readAsStringSync()) as Map)['frames'] as Map)[frame] as Map)['knownDrift']
                as List? ??
            const [])
        .cast<String>()
        .toSet();

Future<void> _loadFonts() async {
  final cache = '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
  Future<ByteData> bytes(String name) async => ByteData.sublistView(File('$cache/$name').readAsBytesSync());
  await (FontLoader('Roboto')
        ..addFont(bytes('Roboto-Regular.ttf'))
        ..addFont(bytes('Roboto-Medium.ttf')))
      .load();
  await (FontLoader('MaterialIcons')..addFont(bytes('MaterialIcons-Regular.otf'))).load();
}

void main() {
  final renderDir = Platform.environment['RENDER_DIR'];
  late Directory dir;
  late LocalVaultStorage storage;
  late VaultIndex index;
  final shot = GlobalKey();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('family-board');
    storage = LocalVaultStorage(dir);
    Directory('${dir.path}/people').createSync();
    for (final p in _people) {
      File('${dir.path}/people/${p.$1}.typ').writeAsStringSync(
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "${p.$1}", title: "${p.$2}", kind: "person")\n\n'
        '${p.$3}\n',
      );
    }
    final notes = [for (final p in _people) _note(p)];
    index = VaultIndex(notesByPath: {for (final n in notes) n.path: n}, backlinksByTarget: const {});
  });
  tearDown(() => deleteTempDir(dir));

  Future<Board> draw(WidgetTester tester) async => (await tester.runAsync(
    () => createFamilyTreeBoard(
      FamilyTreeHost(storage: storage, index: index, onOpenBoard: (_, _) {}),
      index.notes.firstWhere((n) => n.id == 'ann'),
    ),
  ))!;

  testWidgets('More > Family tree draws the best-linked person, then reopens the saved tree (F-004)', (tester) async {
    final host = FamilyTreeHost(storage: storage, index: index);
    final first = await tester.runAsync(() => openFamilyTreeBoard(host));
    // Kate has the most links (parents John and Jane, partners Max and Leo).
    expect(first?.scopeEntity, 'kate');
    expect(first!.cards.where((c) => c.type == 'person'), hasLength(_people.length));
    // A tree saved later (here: Ann's) is the one that opens next.
    final ann = (await tester.runAsync(() => createFamilyTreeBoard(host, index.notes.firstWhere((n) => n.id == 'ann'))))!;
    File('${dir.path}/${boardPath(ann.id)}').setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    final again = await tester.runAsync(() => openFamilyTreeBoard(host));
    expect(again?.id, ann.id);
  });

  testWidgets('More > Family tree finds nothing in a vault without family links', (tester) async {
    final empty = VaultIndex(notesByPath: const {}, backlinksByTarget: const {});
    final board = await tester.runAsync(() => openFamilyTreeBoard(FamilyTreeHost(storage: storage, index: empty)));
    expect(board, isNull);
  });

  Future<void> open(WidgetTester tester, Board board, Brightness brightness, {Size size = const Size(360, 776)}) async {
    if (renderDir != null) await tester.runAsync(_loadFonts);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: anthorumTheme(brightness),
          home: Whiteboard(board: board, storage: storage, index: index),
        ),
      ),
    );
    await tester.pump();
    // Each card in view reads its note for the line under the name; cards out
    // of view are empty.
    await settleUntil(tester, () {
      final texts = [
        for (final c in board.cards.where((c) => c.type == 'person'))
          find
              .descendant(of: find.byKey(ValueKey('board-card-${c.id}')), matching: find.byType(Text))
              .evaluate()
              .length,
      ];
      return texts.any((n) => n >= 2) && !texts.contains(1);
    });
  }

  Future<void> save(WidgetTester tester, String name, Board board) async {
    if (renderDir == null) return;
    await tester.runAsync(() async {
      final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(renderDir).createSync(recursive: true);
      File('$renderDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
    final rects = <String, List<double>>{};
    for (final c in board.cards) {
      final finder = find.byKey(ValueKey('board-card-${c.id}'));
      if (c.type == 'point') continue;
      if (finder.evaluate().isEmpty) continue;
      final r = tester.getRect(finder);
      rects[c.id] = [r.left, r.top, r.width, r.height];
    }
    final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    final m = viewer.transformationController!.value;
    final canvas = tester.getTopLeft(find.byType(InteractiveViewer));
    File('$renderDir/$name.json').writeAsStringSync(jsonEncode({
      'board': board.toJson(),
      'cards': rects,
      'zoom': m.storage[0],
      'tx': m.storage[12] + canvas.dx,
      'ty': m.storage[13] + canvas.dy,
    }));
  }

  testWidgets('a drawing that finds fewer people keeps the saved tree', (tester) async {
    final full = await draw(tester);
    expect(full.id, 'family-ann');
    // The data loses every link (as 0.38.4 did with bare-id spouses).
    final ann = index.notes.firstWhere((n) => n.id == 'ann');
    index = VaultIndex(
      notesByPath: {
        ann.path: NoteRef(id: ann.id, path: ann.path, title: ann.title, kind: 'person', outgoingLinks: const []),
      },
      backlinksByTarget: const {},
    );
    final again = await draw(tester);
    expect(again.id, 'family-ann');
    expect(again.cards.where((c) => c.type == 'person').length, _people.length);
    expect(await tester.runAsync(() => storage.exists(boardPath('family-ann-2'))), isFalse);
  });

  testWidgets('an equal or fuller drawing is saved as a new board', (tester) async {
    expect((await draw(tester)).id, 'family-ann');
    expect((await draw(tester)).id, 'family-ann-2');
  });

  testWidgets('render: the whole tree on a wide window', (tester) async {
    final board = await draw(tester);
    await open(tester, board, Brightness.dark, size: const Size(1440, 640));
    await save(tester, 'family_tree_board_wide', board);
  }, skip: renderDir == null);

  for (final brightness in Brightness.values) {
    testWidgets('w64_family_tree_board ${brightness.name}: the whole tree fitted, generations in rows', (tester) async {
      final board = await draw(tester);
      await open(tester, board, brightness);
      await tester.tap(find.byTooltip('Whole tree'));
      await tester.pump();
      await tester.pump();
      await save(tester, 'family_tree_board_${brightness.name}', board);
      final view = tester.getRect(find.byType(InteractiveViewer));
      final cards = {
        for (final c in board.cards.where((c) => c.type == 'person'))
          c.id: tester.getRect(find.byKey(ValueKey('board-card-${c.id}'))),
      };
      // The whole tree shows, centred across, starting near the top.
      for (final r in cards.values) {
        expect(view.contains(r.topLeft) && view.contains(r.bottomRight), isTrue);
      }
      final top = cards.values.map((r) => r.top).reduce((a, b) => a < b ? a : b);
      expect(top - view.top, lessThan(24));
      final lo = cards.values.map((r) => r.left).reduce((a, b) => a < b ? a : b);
      final hi = cards.values.map((r) => r.right).reduce((a, b) => a > b ? a : b);
      expect(((lo - view.left) - (view.right - hi)).abs(), lessThan(2));
      // Ann's husband and his sister on her row; Kate's ex beside her.
      double row(String id) => cards[id]!.top;
      expect(row('tom'), row('ann'));
      expect(row('kate'), row('ann'));
      expect(row('max'), row('kate'));
      expect(row('leo'), row('kate'));
      // Kate between her ex and her husband, a daughter under each couple.
      final kate = cards['kate']!.left, max = cards['max']!.left, leo = cards['leo']!.left;
      expect((kate - max).sign, -(kate - leo).sign);
      expect(row('mia'), row('lily'));
      expect(row('john'), lessThan(row('tom')));
      expect(row('lily'), greaterThan(row('kate')));
      // Connector corners draw no card; nothing shows raw markup.
      expect(find.byKey(const ValueKey('board-card-u:ann+tom')), findsNothing);
      expect(find.textContaining('#tylog'), findsNothing);
      final result = compareScreen(
        tester,
        frameDigest(_spec('w64_family_tree_board', brightness)),
        brightness: brightness,
        knownDrift: _drift('w64_family_tree_board'),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('w64_family_tree_board_zoom ${brightness.name}: cards show names and a plain line', (tester) async {
      final max = index.notesByPath['people/max.typ']!;
      index = VaultIndex(
        notesByPath: {
          ...index.notesByPath,
          max.path: NoteRef(
            id: max.id,
            path: max.path,
            title: max.title,
            kind: 'person',
            outgoingLinks: const [],
            properties: {...max.properties, 'pictures': 'assets/people/max.png'},
          ),
        },
        backlinksByTarget: const {},
      );
      final face = File('/tmp/pic/face.png');
      if (renderDir != null && face.existsSync()) {
        Directory('${dir.path}/assets/people').createSync(recursive: true);
        face.copySync('${dir.path}/assets/people/max.png');
      }
      final drawn = await draw(tester);
      // Zoomed in on Kate and her ex-husband Max (divorced: dashed, with years).
      final board = Board.fromJson({
        ...drawn.toJson(),
        'viewport': const BoardViewport(x: -729, y: -149, zoom: 0.8).toJson(),
      });
      await open(tester, board, brightness);
      await save(tester, 'family_tree_board_zoom_${brightness.name}', board);
      expect(find.text('Kate Park'), findsOneWidget);
      // His picture beside the name (here its file is missing: the person icon).
      expect(find.byKey(const ValueKey('person-picture-max')), findsOneWidget);
      expect(find.text('Max Moss'), findsOneWidget);
      expect(find.textContaining('#tylog'), findsNothing);
      final result = compareScreen(
        tester,
        frameDigest(_spec('w64_family_tree_board_zoom', brightness)),
        brightness: brightness,
        knownDrift: _drift('w64_family_tree_board_zoom'),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
