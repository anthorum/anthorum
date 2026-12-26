import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/reading_log.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/temp_dir.dart';
import '../support/typst_compile.dart';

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

Future<(Completer<bool>, List<String>)> _mount(
  WidgetTester tester,
  List<String> logged,
) async {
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
        onTaskAdded: (entity, text) => logged.add('${entity.id}|$text'),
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
  testWidgets('a + task is logged on today only after it is saved (W66.N24)', (
    tester,
  ) async {
    final logged = <String>[];
    final (write, _) = await _mount(tester, logged);
    expect(logged, isEmpty);
    write.complete(true);
    await _io(tester);
    expect(logged, ['p|Book the table']);
  });

  testWidgets('a failed save logs nothing', (tester) async {
    final logged = <String>[];
    final (write, _) = await _mount(tester, logged);
    write.complete(false);
    await _io(tester);
    await tester.pumpAndSettle();
    expect(logged, isEmpty);
  });

  testWidgets('the today line compiles and links the entity', (tester) async {
    final line = boardTaskLogLine(
      '20261102-104635-tylog',
      'TyLog #1',
      'Fix @ rows *now*',
    );
    expect(
      line,
      startsWith('- Added task #tylog.ref-note("20261102-104635-tylog")'),
    );
    await expectTypstCompiles(
      tester,
      '#import "/_system/tylog.typ" as tylog\n\n$line\n',
    );
  });
}
