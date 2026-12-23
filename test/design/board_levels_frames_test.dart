import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/board_table.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Two levels over the tasks: a prototype, its phases and their tasks. Phase 1
/// has its own end, which a task below passes. Today is 20 December 2026.
final _tasks = [
  _task('m', 'Prototype'),
  _task('p1', 'Phase 1 Build', parent: 'm', due: '2026-12-23'),
  _task(
    'a',
    'Order parts',
    parent: 'p1',
    status: 'done',
    from: '2026-12-16',
    due: '2026-12-19',
    cost: '40',
  ),
  _task(
    'b',
    'Wire the hub',
    parent: 'p1',
    status: 'doing',
    priority: 'high',
    from: '2026-12-21',
    due: '2026-12-28',
    cost: '120',
    work: const {
      'done-when': 'The hub answers on the garden network',
      'files': 'firmware/hub.ino, firmware/wifi.h#connect',
      'pictures': 'assets/boards/garden/hub.jpg, assets/boards/garden/box.jpg',
    },
  ),
  _task('c', 'Label boxes', parent: 'p1'),
  _task('p2', 'Phase 2 Field test', parent: 'm'),
  _task(
    'd',
    'Outdoor run',
    parent: 'p2',
    from: '2026-12-30',
    due: '2027-01-02',
  ),
  _task('u', 'Write notes'),
];

TaskRef _task(
  String id,
  String text, {
  String status = 'todo',
  String priority = 'normal',
  String? from,
  String? due,
  String? parent,
  String? cost,
  Map<String, Object?> work = const {},
}) => TaskRef(
  id: id,
  notePath: 'garden.typ',
  text: text,
  status: status,
  priority: priority,
  scheduled: from,
  due: due,
  properties: {'parent': ?parent, 'cost': ?cost, ...work},
);

void main() {
  setUp(() => GanttView.debugToday = DateTime(2026, 12, 20));
  tearDown(() => GanttView.debugToday = null);

  for (final frame in [
    'gantt_levels',
    'gantt_levels_desktop',
    'task_edit_sheet',
    'task_edit_dialog',
    'board_table',
    'board_table_desktop',
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name}', (tester) async {
        final table = frame.startsWith('board_table');
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        final desktop = spec['size'] == 'desktop';
        debugDefaultTargetPlatformOverride = desktop
            ? TargetPlatform.macOS
            : TargetPlatform.android;
        // The test font is wider than the real one, and the grid builds only
        // the columns on screen, so the table gets more room than its frame.
        tester.view.physicalSize = desktop
            ? Size(table ? 2000 : 1280, 800)
            : const Size(360, 776);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('levels-frames'),
        ))!;
        addTearDown(() => deleteTempDir(dir));
        final vault = Vault(dir);
        const entity = NoteRef(
          id: 'garden',
          path: 'garden.typ',
          title: 'Garden sensors',
          outgoingLinks: [],
        );
        final index = VaultIndex(
          notesByPath: const {'garden.typ': entity},
          backlinksByTarget: const {},
          tasks: _tasks,
        );
        await tester.runAsync(() async {
          await vault.storage.createDirectory('boards');
          await writeBoard(
            vault.storage,
            Board(
              id: 'garden',
              title: 'Garden sensors',
              scopeEntity: 'garden',
              layout: table ? 'table' : 'gantt',
              extra: const {
                'fields': [
                  {'key': 'cost', 'type': 'number', 'label': 'Cost'},
                ],
              },
            ),
          );
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: UnifiedBoard(
              entity: entity,
              vault: vault,
              index: index,
              setStatus: (_, _) async {},
              mutateNote: (_, _) async => false,
              refreshIndex: () async => index,
            ),
          ),
        );
        for (
          var i = 0;
          i < 300 &&
              find.byType(table ? BoardTable : GanttView).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        for (final parent in ['m', 'p1']) {
          await tester.tap(find.byKey(ValueKey('board-fold-$parent')));
          await tester.pumpAndSettle();
        }
        if (frame.startsWith('task_edit_')) {
          await tester.tap(find.byKey(const ValueKey('gantt-bar-b')));
          await tester.pumpAndSettle();
        }
        if (frame == 'task_edit_dialog') {
          final cancel = tester.getCenter(find.text('Cancel'));
          final save = tester.getCenter(find.text('Save'));
          expect(cancel.dx, lessThan(save.dx));
          expect(cancel.dy, save.dy);
        }
        final digest = frameDigest(spec);
        final result = compareScreen(
          tester,
          digest,
          brightness: brightness,
          // The grid builds its pinned cells apart from the others.
          unordered: {
            // Fixed actions can sit above scrolled fields in screen order.
            if (frame == 'task_edit_dialog') ...['Cancel', 'Save'],
            if (table)
              for (final text in digest.texts) text.text,
          },
        );
        debugDefaultTargetPlatformOverride = null;
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
