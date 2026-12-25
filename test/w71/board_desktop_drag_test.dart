import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/temp_dir.dart';

void main() {
  for (final scenario in [
    (platform: TargetPlatform.macOS, kind: PointerDeviceKind.mouse),
    (platform: TargetPlatform.android, kind: PointerDeviceKind.touch),
  ]) {
    testWidgets(
      'immediate ${scenario.kind.name} drag on ${scenario.platform.name}',
      (tester) async {
        debugDefaultTargetPlatformOverride = scenario.platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await tester.binding.setSurfaceSize(const Size(1600, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final dir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('entity-board'),
        );
        if (dir == null) throw StateError('Could not create test vault');
        addTearDown(() => deleteTempDir(dir));
        final vault = Vault(dir);
        const entity = NoteRef(
          id: 'project',
          path: 'notes/project.typ',
          title: 'Project',
          outgoingLinks: [],
        );
        var source = '#tylog.task(id: "task", text: "A task", status: "todo")';
        VaultIndex makeIndex() => VaultIndex(
          notesByPath: const {'notes/project.typ': entity},
          backlinksByTarget: const {},
          tasks: [
            TaskRef(
              id: 'task',
              notePath: 'notes/project.typ',
              text: 'A task',
              status: taskField(
                locateTypstCalls(
                  source,
                  names: const {'tylog.task'},
                ).first.source,
                'status',
              )!,
            ),
          ],
        );
        Future<void> settleIo() async {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }

        await tester.pumpWidget(
          MaterialApp(
            home: UnifiedBoard(
              entity: entity,
              vault: vault,
              index: makeIndex(),
              setStatus: (task, status) async {
                source = applyTaskStatus(
                  source,
                  task.id,
                  status,
                  DateTime.utc(2026),
                );
              },
              mutateNote: (_, _) async => false,
              refreshIndex: () async => makeIndex(),
            ),
          ),
        );
        for (var i = 0; i < 50 && find.text('A task').evaluate().isEmpty; i++) {
          await settleIo();
        }
        expect(find.text('A task'), findsOneWidget);
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('A task')),
          kind: scenario.kind,
        );
        final destination =
            tester.getBottomLeft(
              find.byKey(const ValueKey('board-column-done')),
            ) +
            const Offset(100, -30);
        final start = tester.getCenter(find.text('A task'));
        for (var i = 1; i <= 5; i++) {
          await gesture.moveTo(start + (destination - start) * (i / 5));
          await tester.pump();
        }
        await gesture.up();
        await tester.pump();
        await settleIo();
        if (scenario.platform == TargetPlatform.macOS) {
          expect(source, contains('status: "done"'));
        } else {
          expect(source, contains('status: "todo"'));
        }
        expect(
          await tester.runAsync(() => vault.storage.exists('boards')),
          isFalse,
        );
      },
    );
  }
}
