import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/temp_dir.dart';

Future<Directory> _tmp(WidgetTester tester) async {
  final dir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('w67-board'),
  );
  if (dir == null) throw StateError('No temp directory');
  addTearDown(() => deleteTempDir(dir));
  return dir;
}

/// Frames are pumped outside runAsync; the board load needs real I/O time.
Future<void> _io(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump();
}

Future<(Completer<bool>, List<String>)> _mount(WidgetTester tester) async {
  final dir = await _tmp(tester);
  const entity = NoteRef(
    id: 'p',
    path: 'notes/p.typ',
    title: 'Trip',
    outgoingLinks: [],
  );
  const index = VaultIndex(
    notesByPath: {'notes/p.typ': entity},
    backlinksByTarget: {},
  );
  final write = Completer<bool>();
  final started = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: EntityBoard(
        boardId: 'optimistic',
        entity: entity,
        vault: Vault(dir),
        index: index,
        setStatus: (_, _) async {},
        mutateNote: (path, edit) {
          started.add(path);
          return write.future;
        },
        refreshIndex: () async => index,
      ),
    ),
  );
  for (
    var i = 0;
    i < 100 && find.byKey(const Key('board-add-task')).evaluate().isEmpty;
    i++
  ) {
    await _io(tester);
  }
  await tester.tap(find.byKey(const Key('board-add-task')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('board-new-task-text')),
    'Book the table',
  );
  await tester.tap(find.text('Add'));
  await tester.pump(const Duration(milliseconds: 400));
  // Wait for a visible state: the card, or the write having started.
  for (
    var i = 0;
    i < 100 &&
        started.isEmpty &&
        find.widgetWithText(Card, 'Book the table').evaluate().isEmpty;
    i++
  ) {
    await _io(tester);
  }
  return (write, started);
}

void main() {
  testWidgets('the card shows before the slow write returns', (tester) async {
    final (write, _) = await _mount(tester);
    await tester.pump();
    expect(find.widgetWithText(Card, 'Book the table'), findsOneWidget);
    write.complete(true);
    await _io(tester);
    expect(find.widgetWithText(Card, 'Book the table'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refused write takes the card back and says so', (
    tester,
  ) async {
    final (write, _) = await _mount(tester);
    write.complete(false);
    for (
      var i = 0;
      i < 50 && find.textContaining('Could not add task').evaluate().isEmpty;
      i++
    ) {
      await _io(tester);
    }
    expect(find.textContaining('Could not add task'), findsOneWidget);
    expect(find.widgetWithText(Card, 'Book the table'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
