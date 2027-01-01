import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import '../support/filter_editor.dart';
import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

TaskRef _task(
  String id,
  String text, {
  String priority = 'high',
  String? column = 'backlog',
  String? parent,
  String? due,
  String? pictures,
}) => TaskRef(
  id: id,
  notePath: 'garden.typ',
  text: text,
  priority: priority,
  due: due,
  properties: {'column': ?column, 'parent': ?parent, 'pictures': ?pictures},
);

/// Two phases and their tasks; the filter hides the phases themselves
/// (normal priority) and Paint shed.
final _tasks = [
  _task('m1', 'Phase 1 Build', priority: 'normal'),
  _task('m2', 'Phase 2 Field test', priority: 'normal'),
  _task(
    'a',
    'Wire the hub',
    priority: 'urgent',
    parent: 'm1',
    due: '2026-12-26',
    pictures: 'assets/boards/garden/hub.jpg',
  ),
  _task('b', 'Order parts', parent: 'm1'),
  _task('c', 'Ask the lab', parent: 'm2', due: '2027-01-06'),
  _task('d', 'Pick sensors', parent: 'm1', column: null),
  _task('e', 'Paint shed', priority: 'low'),
];

const _open = DatabaseView(
  id: 'v1',
  name: 'Urgent by phase',
  filter: FilterCondition('priority', FilterOp.anyOf, ['urgent', 'high']),
  group: 'parent',
);

final _view = jsonEncode(_open.toJson());

void main() {
  for (final frame in [
    'kanban_board',
    'kanban_board_empty',
    'board_filter_sheet',
    'filter_editor',
  ]) {
    final empty = frame == 'kanban_board_empty';
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name}', (tester) async {
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view.physicalSize = const Size(360, 776);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('board-filter-frames'),
        ))!;
        addTearDown(() => deleteTempDir(dir));
        const entity = NoteRef(
          id: 'garden',
          path: 'garden.typ',
          title: 'Garden sensors',
          outgoingLinks: [],
        );
        final index = VaultIndex(
          notesByPath: const {'garden.typ': entity},
          backlinksByTarget: const {},
          tasks: empty ? const [] : _tasks,
        );
        final vault = Vault(dir);
        // The editor frame has no saved views.
        if (frame == 'board_filter_sheet') {
          await tester.runAsync(() async {
            await vault.storage.createDirectory('boards');
            await writeBoard(
              vault.storage,
              boardWithViews(
                const Board(
                  id: 'garden',
                  title: 'Garden sensors',
                  scopeEntity: 'garden',
                ),
                const [_open, DatabaseView(id: 'v2', name: 'This week')],
              ),
            );
          });
        }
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
              savedView: empty ? null : _view,
            ),
          ),
        );
        for (
          var i = 0;
          i < 300 &&
              find.text(empty ? 'Add task' : 'Wire the hub').evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byType(EntityBoard), findsOneWidget);
        if (!frame.startsWith('kanban_board')) {
          await tester.tap(find.byTooltip('Filter and group'));
          await tester.pumpAndSettle();
        }
        if (frame == 'filter_editor') {
          await startFilter(tester, 'Status', 'is any of');
          await tapFilterChip(tester, 'Backlog');
          await tapFilterChip(tester, 'Todo');
        }
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          // Two columns side by side: their cards interleave top to bottom.
          unordered: const {
            'Todo',
            'Phase 1 Build · 1',
            'Pick sensors',
            'high',
            // The counts beside the two titles.
            '3',
            '1',
            // The labels of the two menus share a line, then their values.
            'Status',
            'is any of',
          },
        );
        debugDefaultTargetPlatformOverride = null;
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
