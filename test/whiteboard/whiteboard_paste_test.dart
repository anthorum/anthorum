import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_pictures.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

/// A real PNG of one grey level, [w] by [h] pixels.
Uint8List png(int w, int h, {int level = 128}) {
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  List<int> chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    var crc = 0xFFFFFFFF;
    for (final b in body) {
      crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8);
    }
    crc ^= 0xFFFFFFFF;
    List<int> four(int v) => [
      v >> 24 & 255,
      v >> 16 & 255,
      v >> 8 & 255,
      v & 255,
    ];
    return [...four(data.length), ...body, ...four(crc)];
  }

  List<int> four(int v) => [
    v >> 24 & 255,
    v >> 16 & 255,
    v >> 8 & 255,
    v & 255,
  ];
  final rows = [
    for (var y = 0; y < h; y++) ...[0, ...List.filled(w, level)],
  ];
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [...four(w), ...four(h), 8, 0, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(rows)),
    ...chunk('IEND', const []),
  ]);
}

typedef _OnDrop = void Function(List<DroppedFile> files, Offset at);

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  // What the made-up clipboard holds, and the board's drop callback.
  Uint8List? clipImage;
  var clipFiles = <String>[];
  String? clipText;
  _OnDrop? drop;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-paste');
    storage = LocalVaultStorage(dir);
    clipImage = null;
    clipFiles = [];
    clipText = null;
    drop = null;
    BoardPictureSource.current = BoardPictureSource(
      image: () async => clipImage,
      files: () async => clipFiles,
      target: (child, onDrop) {
        drop = onDrop;
        return child;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            return clipText == null ? null : {'text': clipText};
          }
          return null;
        });
  });
  tearDown(() async {
    BoardPictureSource.current = const BoardPictureSource();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await deleteTempDir(dir);
  });

  const empty = Board(id: 'mood', title: 'Mood board', layout: 'free');
  Rect box(BoardCard c) => Rect.fromLTWH(
    c.x.toDouble(),
    c.y.toDouble(),
    c.w.toDouble(),
    c.h.toDouble(),
  );

  Future<dynamic> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Whiteboard(board: empty, storage: storage, index: null),
      ),
    );
    await tester.pump();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  /// Ends a test: lets the save timer run, then takes the board down.
  Future<void> close(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  Future<void> paste(WidgetTester tester, dynamic state) async {
    await tester.runAsync(() => state.paste() as Future<void>);
    await tester.pump();
  }

  /// Storing pictures is real file work: waits in real time for [count]
  /// cards. A picture still loading spins for ever, so never pumpAndSettle.
  Future<List<BoardCard>> cards(
    WidgetTester tester,
    dynamic state,
    int count,
  ) async {
    for (var i = 0; i < 100; i++) {
      if ((state.board as Board).cards.length == count) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump();
    final found = (state.board as Board).cards;
    expect(found, hasLength(count));
    return found;
  }

  /// Three picture files and what a drop hands over for them.
  List<DroppedFile> pictureFiles() {
    final folder = Directory('${dir.path}/outside')..createSync();
    return [
      for (final (name, bytes) in [
        ('oak.png', png(40, 20)),
        ('ash.PNG', png(20, 40, level: 60)),
        ('elm.png', png(30, 30, level: 200)),
      ])
        () {
          final file = File('${folder.path}/$name')..writeAsBytesSync(bytes);
          return (name: name, read: file.readAsBytes);
        }(),
    ];
  }

  testWidgets('a pasted picture is one picture card, kept in the vault', (
    tester,
  ) async {
    final state = await open(tester);
    clipImage = png(40, 20);
    // Text that says nothing does not stand in the picture's way.
    clipText = ' \n';
    await paste(tester, state);
    final card = (await cards(tester, state, 1)).single;
    expect(card.type, 'asset');
    expect((card.w, card.h), (240, 120));
    expect(card.extra['name'], 'Pasted picture.png');
    final file = File('${dir.path}/${card.ref}');
    expect(file.existsSync(), isTrue);
    expect(file.readAsBytesSync(), png(40, 20));
    expect(state.selection.cards, {card.id});

    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect((state.board as Board).cards, isEmpty);
    await close(tester);
  });

  testWidgets('copied picture files paste as cards; other copied files do '
      'not', (tester) async {
    final state = await open(tester);
    final folder = Directory('${dir.path}/outside')..createSync();
    File('${folder.path}/oak.png').writeAsBytesSync(png(40, 20));
    File('${folder.path}/list.txt').writeAsStringSync('milk');
    clipFiles = ['${folder.path}/oak.png', '${folder.path}/list.txt'];
    await paste(tester, state);
    final card = (await cards(tester, state, 1)).single;
    expect(card.type, 'asset');
    expect(card.extra['name'], 'oak.png');
    expect(File('${dir.path}/${card.ref}').existsSync(), isTrue);
    await close(tester);
  });

  testWidgets('with no picture on the clipboard text and links paste as '
      'before', (tester) async {
    final state = await open(tester);
    clipText = 'plain words';
    await paste(tester, state);
    clipText = 'https://example.org/page';
    await paste(tester, state);
    // Bytes that are no picture are not one either.
    clipImage = Uint8List.fromList([1, 2, 3, 4]);
    clipText = 'more words';
    await paste(tester, state);
    final found = (state.board as Board).cards;
    expect(
      [for (final c in found) (c.type, c.text ?? c.ref)],
      [
        ('text', 'plain words'),
        ('url', 'https://example.org/page'),
        ('text', 'more words'),
      ],
    );
    expect(Directory('${dir.path}/assets').existsSync(), isFalse);
    await close(tester);
  });

  testWidgets('three picture files dropped at a point are three cards there '
      'that do not overlap; one undo takes all three away', (tester) async {
    final state = await open(tester);
    expect(drop, isNotNull);
    final files = pictureFiles();
    const at = Offset(300, 250);
    final point =
        (state.transform as TransformationController).toScene(at) -
        const Offset(50000, 50000);
    drop!(files, at);
    final found = await cards(tester, state, 3);
    expect({for (final c in found) c.type}, {'asset'});
    expect(
      [for (final c in found) c.extra['name']],
      ['oak.png', 'ash.PNG', 'elm.png'],
    );
    for (var i = 0; i < found.length; i++) {
      for (var j = i + 1; j < found.length; j++) {
        expect(box(found[i]).overlaps(box(found[j])), isFalse);
      }
    }
    // The three together lie around the point of the drop.
    final all = found.map(box).reduce((a, b) => a.expandToInclude(b));
    expect((all.center - point).distance, lessThan(12));
    for (final c in found) {
      expect(File('${dir.path}/${c.ref}').existsSync(), isTrue);
    }
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect((state.board as Board).cards, isEmpty);
    await close(tester);
  });

  testWidgets('a dropped text file makes no card and says why once', (
    tester,
  ) async {
    final state = await open(tester);
    final note = File('${dir.path}/list.txt')..writeAsStringSync('milk');
    drop!([
      (name: 'list.txt', read: note.readAsBytes),
      (name: 'more.pdf', read: note.readAsBytes),
    ], const Offset(300, 250));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect((state.board as Board).cards, isEmpty);
    expect(
      find.text('Only pictures can be dropped on a whiteboard.'),
      findsOne,
    );
    expect(Directory('${dir.path}/assets').existsSync(), isFalse);
    // Past the snack, so no timer is left.
    await tester.pump(const Duration(seconds: 5));
    await close(tester);
  });

  testWidgets('text copied with a picture of it pastes as text; copied '
      'picture files still go first', (tester) async {
    final state = await open(tester);
    // A spreadsheet offers the copied cells as text and as a picture.
    clipImage = png(40, 20);
    clipText = 'Oak\t12';
    await paste(tester, state);
    final card = (await cards(tester, state, 1)).single;
    expect((card.type, card.text), ('text', 'Oak\t12'));
    expect(Directory('${dir.path}/assets').existsSync(), isFalse);

    final folder = Directory('${dir.path}/outside')..createSync();
    File('${folder.path}/oak.png').writeAsBytesSync(png(40, 20));
    clipFiles = ['${folder.path}/oak.png'];
    await paste(tester, state);
    final found = await cards(tester, state, 2);
    expect(found.last.type, 'asset');
    expect(found.last.extra['name'], 'oak.png');
    await close(tester);
  });

  testWidgets('one dropped file that cannot be read does not lose the '
      'others, and is said once', (tester) async {
    final state = await open(tester);
    final files = pictureFiles();
    drop!([
      files[0],
      (
        name: 'gone.png',
        read: () async => throw const FileSystemException('gone'),
      ),
      files[2],
      (
        name: 'locked.png',
        read: () async => throw const FileSystemException('locked'),
      ),
    ], const Offset(300, 250));
    final found = await cards(tester, state, 2);
    expect([for (final c in found) c.extra['name']], ['oak.png', 'elm.png']);
    expect(find.text('2 pictures could not be read.'), findsOne);
    // Past the snack: in, shown, out.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SnackBar), findsNothing);

    // Copied files, one of them gone since.
    clipFiles = ['${dir.path}/outside/ash.PNG', '${dir.path}/outside/no.png'];
    await paste(tester, state);
    await cards(tester, state, 3);
    expect(find.text('1 picture could not be read.'), findsOne);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 5));
    await close(tester);
  });
}
