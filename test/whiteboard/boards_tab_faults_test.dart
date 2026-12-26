import 'dart:io';

import 'package:anthorum/widgets/boards_tab.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

/// Library > Boards: a damaged file is seen, the list follows the vault, and
/// a board that could not be made says so.
void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('boards-tab'));
  tearDown(() => deleteTempDir(dir));

  VaultIndex index(String title) => VaultIndex(
    notesByPath: {
      'p.typ': NoteRef(
        id: 'p',
        path: 'p.typ',
        title: title,
        kind: 'project',
        outgoingLinks: const [],
      ),
    },
    backlinksByTarget: const {},
    tasks: const [TaskRef(id: 't', notePath: 'p.typ', text: 'One')],
  );

  Future<void> show(
    WidgetTester tester,
    VaultStorage storage, {
    VaultIndex? index,
    BoardsTabController? controller,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: BoardsTab(storage: storage, index: index, controller: controller),
      ),
    ),
  );

  testWidgets('a damaged board keeps a row; the others open', (tester) async {
    final storage = LocalVaultStorage(dir);
    await tester.runAsync(() async {
      await writeBoard(
        storage,
        const Board(
          id: 'good',
          title: 'Good board',
          layout: 'free',
          cards: [BoardCard(id: 'c', type: 'text', text: 'x')],
        ),
      );
      File('${dir.path}/boards/lost.board.json').writeAsStringSync('{"id":');
    });
    await show(tester, storage);
    await settleUntil(
      tester,
      () => find.text('Good board').evaluate().isNotEmpty,
    );
    expect(find.text('1 card'), findsOneWidget);
    expect(find.byKey(const ValueKey('board-broken-lost')), findsOneWidget);
    expect(find.textContaining('damaged'), findsOneWidget);
  });

  testWidgets('the rows follow a new index', (tester) async {
    final storage = LocalVaultStorage(dir);
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(id: 'p', title: 'Old', scopeEntity: 'p'),
      ),
    );
    await show(tester, storage, index: index('First name'));
    await settleUntil(
      tester,
      () => find.text('First name').evaluate().isNotEmpty,
    );
    expect(find.text('1 task · 0 issues · 0 children'), findsOneWidget);
    await show(tester, storage, index: index('Second name'));
    await tester.pump();
    expect(find.text('Second name'), findsOneWidget);
    expect(find.text('First name'), findsNothing);
  });

  testWidgets('a board that could not be made says so', (tester) async {
    final controller = BoardsTabController();
    await show(tester, _FullStorage(dir), controller: controller);
    await tester.pump();
    controller.newWhiteboard!();
    await settleUntil(
      tester,
      () => find
          .textContaining('Could not add the whiteboard')
          .evaluate()
          .isNotEmpty,
    );
    expect(find.textContaining('Could not add the whiteboard'), findsOneWidget);
    expect(find.textContaining('no room'), findsNothing);
  });
}

class _FullStorage extends LocalVaultStorage {
  _FullStorage(super.root);

  @override
  Future<void> writeText(String path, String content) =>
      throw const FileSystemException('no room');
}
