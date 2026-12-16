// frame: w66_board_viewport
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

Future<(Directory, WidgetTester)> mount(
  WidgetTester tester, {
  bool existing = false,
}) async {
  final dir = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('vp_nofile'),
  ))!;
  addTearDown(() => deleteTempDir(dir));
  final storage = LocalVaultStorage(dir);
  final board = Board(
    id: 'ent',
    title: 'Ent',
    layout: 'free',
    scopeEntity: 'ent',
  );
  String? hash;
  if (existing) {
    hash = await tester.runAsync(() async {
      await writeBoard(storage, board);
      return storage.hash(boardPath('ent'));
    });
  }
  await tester.pumpWidget(
    MaterialApp(
      home: Whiteboard(
        board: board,
        storage: storage,
        index: null,
        initialHash: hash,
      ),
    ),
  );
  await tester.pumpAndSettle();
  for (var i = 0; i < 15; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
  return (dir, tester);
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 600));
  for (var i = 0; i < 25; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
}

Future<void> pan(WidgetTester tester) async {
  final state = tester.state(find.byType(Whiteboard)) as dynamic;
  state.transform.value = Matrix4.identity()..translateByDouble(-40, -30, 0, 1);
  await settle(tester);
}

void main() {
  testWidgets('pan without a board file creates no file', (tester) async {
    final (dir, _) = await mount(tester);
    await pan(tester);
    expect(File('${dir.path}/boards/ent.board.json').existsSync(), isFalse);
    expect(
      Directory('${dir.path}/boards').existsSync() &&
          Directory('${dir.path}/boards').listSync().isNotEmpty,
      isFalse,
    );
  });

  testWidgets('first real edit writes the file with card and viewport', (
    tester,
  ) async {
    final (dir, _) = await mount(tester);
    await pan(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    state.addCard('text', text: 'hello');
    await settle(tester);
    final files = Directory('${dir.path}/boards').listSync();
    expect(files, hasLength(1));
    final text = (files.single as File).readAsStringSync();
    expect(text, contains('hello'));
    expect(parseBoard(text).viewport.x, isNot(0));
  });

  testWidgets('existing file still saves the viewport', (tester) async {
    final (dir, _) = await mount(tester, existing: true);
    await pan(tester);
    final f = File('${dir.path}/boards/ent.board.json');
    expect(parseBoard(f.readAsStringSync()).viewport.x, isNot(0));
  });
}
