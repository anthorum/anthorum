import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

const _entity = NoteRef(id: 'p', path: 'p.typ', title: 'P', outgoingLinks: []);

void main() {
  testWidgets(
    'running card shows mm:ss and Stop; tracked card shows the total (W67.A2-14)',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('card-clock'),
      );
      if (dir == null) throw StateError('No temp directory');
      addTearDown(() => deleteTempDir(dir));
      final vault = Vault(dir);
      final started = DateTime.now()
          .toUtc()
          .subtract(const Duration(seconds: 125))
          .toIso8601String();
      final index = VaultIndex(
        notesByPath: {'p.typ': _entity},
        backlinksByTarget: const {},
        tasks: [
          TaskRef(
            id: 'a',
            notePath: 'p.typ',
            text: 'Running one',
            status: 'doing',
            clocked: [ClockEntry(start: started)],
          ),
          const TaskRef(
            id: 'b',
            notePath: 'p.typ',
            text: 'Tracked one',
            clocked: [
              ClockEntry(
                start: '2026-01-01T10:00:00Z',
                end: '2026-01-01T11:05:00Z',
              ),
            ],
          ),
          const TaskRef(id: 'c', notePath: 'p.typ', text: 'Plain one'),
        ],
      );
      final stopped = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EntityBoard(
            boardId: 'board',
            entity: _entity,
            vault: vault,
            index: index,
            setStatus: (task, status) async =>
                stopped.add('${task.id}:$status'),
            mutateNote: (_, _) async => false,
            refreshIndex: () async => index,
          ),
        ),
      );
      for (
        var i = 0;
        i < 60 && find.text('Running one').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
      }
      expect(find.byKey(const ValueKey('card-time-a')), findsOneWidget);
      final running = tester.widget<Text>(
        find.byKey(const ValueKey('card-time-a')),
      );
      expect(running.data, matches(RegExp(r'^02:\d\d$')));
      expect(find.byKey(const ValueKey('card-stop-a')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('card-time-b'))).data,
        '1h 5m',
      );
      expect(find.byKey(const ValueKey('card-stop-b')), findsNothing);
      expect(find.byKey(const ValueKey('card-time-c')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('card-stop-a')));
      await tester.pump();
      expect(stopped, ['a:todo']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a card with a picture and a running clock keeps room for its text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('card-clock-picture'),
      );
      if (dir == null) throw StateError('No temp directory');
      addTearDown(() => deleteTempDir(dir));
      final vault = Vault(dir);
      final started = DateTime.now()
          .toUtc()
          .subtract(const Duration(seconds: 5))
          .toIso8601String();
      final index = VaultIndex(
        notesByPath: {'p.typ': _entity},
        backlinksByTarget: const {},
        tasks: [
          TaskRef(
            id: 'pic',
            notePath: 'p.typ',
            text: 'Thesis proposal approved',
            status: 'doing',
            clocked: [ClockEntry(start: started)],
            properties: const {'pictures': 'assets/face.png'},
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: EntityBoard(
            boardId: 'board',
            entity: _entity,
            vault: vault,
            index: index,
            setStatus: (_, _) async {},
            mutateNote: (_, _) async => false,
            refreshIndex: () async => index,
          ),
        ),
      );
      final title = find.text('Thesis proposal approved');
      for (var i = 0; i < 60 && title.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
      }
      expect(find.byKey(const ValueKey('card-stop-pic')), findsOneWidget);
      // The clock sits under the text, not beside it.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('card-stop-pic'))).dy,
        greaterThan(tester.getTopLeft(title).dy),
      );
      expect(tester.getSize(title).width, greaterThan(100));
    },
  );
}
