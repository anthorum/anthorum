import 'dart:async';
import 'dart:io';

import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_card_look.dart';
import 'package:anthorum/widgets/whiteboard_ink.dart';
import 'package:anthorum/widgets/whiteboard_pictures.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('board-fault'));
  tearDown(() async {
    BoardPictureSource.current = const BoardPictureSource();
    await deleteTempDir(dir);
  });

  const board = Board(
    id: 'plan',
    title: 'Plan',
    layout: 'free',
    cards: [BoardCard(id: 'c', type: 'text', text: 'Step', x: 20, y: 20)],
  );

  Future<dynamic> open(WidgetTester tester, VaultStorage storage) async {
    final hash = await tester.runAsync(() async {
      await writeBoard(LocalVaultStorage(dir), board);
      return storage.hash(boardPath('plan'));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: board,
          storage: storage,
          index: null,
          initialHash: hash,
          deviceId: 'phone',
        ),
      ),
    );
    await tester.pump();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  testWidgets('words added while the copy of a conflict is written are kept', (
    tester,
  ) async {
    final storage = _SlowCopyStorage(dir);
    final state = await open(tester, storage);
    // Another device changed the board.
    await tester.runAsync(
      () => writeBoard(
        LocalVaultStorage(dir),
        const Board(id: 'plan', title: 'From the computer', layout: 'free'),
      ),
    );
    state.addCard('text', text: 'First words');
    await tester.pump(const Duration(milliseconds: 600));
    await settleUntil(tester, () => storage.copying);
    state.addCard('text', text: 'Late words');
    storage.go.complete();
    await settleUntil(tester, () => state.board.title == 'From the computer');
    final copy = File(
      '${dir.path}/${boardPath('plan.conflict-phone')}',
    ).readAsStringSync();
    expect(copy, contains('First words'));
    expect(copy, contains('Late words'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a clipboard that cannot be read says so', (tester) async {
    BoardPictureSource.current = BoardPictureSource(
      image: () async => throw StateError('raw words'),
      files: () async => const [],
    );
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(await pasteBoardPictures(context, (_) async {}), isTrue);
    await tester.pump();
    expect(find.text('Could not paste the picture.'), findsOneWidget);
    // Text beside it is still pasted.
    expect(
      await pasteBoardPictures(context, (_) async {}, text: 'words'),
      isFalse,
    );
  });

  test('a pen stroke is worked out once', () {
    const stroke = BoardStroke(
      id: 's',
      points: [InkPoint(0, 0), InkPoint(10, 10)],
    );
    expect(identical(strokeOutline(stroke), strokeOutline(stroke)), isTrue);
  });

  test('a colour is #rrggbb and nothing else', () {
    expect(boardHexColor('#FF0000'), const Color(0xFFFF0000));
    for (final bad in ['#f00', 'red', 12, null]) {
      expect(boardHexColor(bad), isNull);
    }
  });
}

/// Holds the first copy of a conflict until [go].
class _SlowCopyStorage extends LocalVaultStorage {
  _SlowCopyStorage(super.root);
  final go = Completer<void>();
  bool copying = false;

  @override
  Future<void> writeText(String path, String content) async {
    await super.writeText(path, content);
    if (path.contains('.conflict-') && !copying) {
      copying = true;
      await go.future;
    }
  }
}
