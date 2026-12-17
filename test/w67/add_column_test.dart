import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

const _entity = NoteRef(
  id: 'p',
  path: 'p.typ',
  title: 'P',
  outgoingLinks: [],
);

void main() {
  testWidgets('Add column appends a custom column to the board file only (W67.A2-33)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('add-column'),
    );
    if (dir == null) throw StateError('No temp directory');
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await tester.runAsync(
      () => writeBoard(
        vault.storage,
        Board.fromJson({
          'id': 'board',
          'title': 'P',
          'scopeEntity': 'p',
          'columns': {
            'field': 'status',
            'values': ['todo', 'doing', 'done'],
          },
        }),
      ),
    );
    final index = VaultIndex(
      notesByPath: {'p.typ': _entity},
      backlinksByTarget: const {},
      tasks: const [TaskRef(id: 'a', notePath: 'p.typ', text: 'Alpha')],
    );
    final statuses = <String>[];
    final writes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EntityBoard(
          boardId: 'board',
          entity: _entity,
          vault: vault,
          index: index,
          setStatus: (task, status) async => statuses.add(status),
          mutateNote: (path, change) async {
            writes.add(path);
            return true;
          },
          refreshIndex: () async => index,
        ),
      ),
    );
    for (var i = 0; i < 60 && find.text('Alpha').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('board-add-column')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board-add-column')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Blocked');
    await tester.tap(find.text('Add'));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('board-column-blocked')), findsOneWidget);
    final saved = await tester.runAsync(() => readBoard(vault.storage, 'board'));
    expect(saved!.columns.values, ['todo', 'doing', 'done', 'blocked']);
    expect(statuses, isEmpty);
    expect(writes, isEmpty);
  });
}
