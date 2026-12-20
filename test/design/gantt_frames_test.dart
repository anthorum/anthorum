import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Fake project: six dated tasks (one late, one milestone, two followers)
/// and four without dates. Today is Sunday 20 December 2026.
final ganttTasks = [
  _task('t1', 'Pick sensors', 'done', '2026-12-15', '2026-12-17', who: 'Ana'),
  _task('t2', 'Order parts', 'doing', '2026-12-16', '2026-12-19', who: 'Ana'),
  _task('t3', 'Wire the hub', 'doing', '2026-12-21', '2026-12-26', who: 'Ben'),
  _task(
    't4',
    'Write firmware',
    'todo',
    '2026-12-27',
    '2026-12-30',
    who: 'Ana',
    deps: ['t3'],
  ),
  _task(
    't5',
    'Field test',
    'todo',
    '2026-12-31',
    '2027-01-06',
    who: 'Ben',
    deps: ['t4'],
  ),
  _task('t6', 'Demo day', 'todo', null, '2027-01-08'),
  _task('u1', 'Buy cable', 'todo', null, null),
  _task('u2', 'Ask the lab', 'todo', null, null),
  _task('u3', 'Label boxes', 'todo', null, null),
  _task('u4', 'Write notes', 'todo', null, null),
];

TaskRef _task(
  String id,
  String text,
  String status,
  String? scheduled,
  String? due, {
  String? who,
  List<String> deps = const [],
}) => TaskRef(
  id: id,
  notePath: 'garden.typ',
  text: text,
  status: status,
  scheduled: scheduled,
  due: due,
  assignees: [?who],
  dependencies: deps,
);

void main() {
  setUp(() => GanttView.debugToday = DateTime(2026, 12, 20));
  tearDown(() => GanttView.debugToday = null);

  for (final frame in ['gantt_board', 'gantt_board_desktop']) {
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
        final desktop = spec['size'] == 'desktop';
        debugDefaultTargetPlatformOverride = desktop
            ? TargetPlatform.macOS
            : TargetPlatform.android;
        tester.view.physicalSize = desktop
            ? const Size(1280, 800)
            : const Size(360, 776);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('gantt-frames'),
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
          tasks: ganttTasks,
        );
        await tester.runAsync(() async {
          await vault.storage.createDirectory('boards');
          await writeBoard(
            vault.storage,
            const Board(
              id: 'garden',
              title: 'Garden sensors',
              scopeEntity: 'garden',
              layout: 'gantt',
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
          i < 300 && find.byType(GanttView).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byType(GanttView), findsOneWidget);
        final screens =
            (jsonDecode(File('design/screens.json').readAsStringSync())
                    as Map)['frames']
                as Map;
        final drift =
            ((screens[frame] as Map?)?['knownDrift'] as List? ?? const [])
                .cast<String>()
                .toSet();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          knownDrift: drift,
        );
        debugDefaultTargetPlatformOverride = null;
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
