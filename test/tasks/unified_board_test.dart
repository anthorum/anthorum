import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

void main() {
  testWidgets('switch persists view and saves fallback canvas to entity board', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('unified-board'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    const entity = NoteRef(
      id: 'project',
      path: 'project.typ',
      title: 'Project',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'project.typ': entity},
      backlinksByTarget: {},
    );
    const legacy =
        '{"schema":2,"id":"project-wb","title":"Old","layout":"free","cards":[{"id":"old","type":"text","text":"Legacy card","x":30,"y":30}],"frames":[],"edges":[],"viewport":{"x":0,"y":0,"zoom":1}}';
    await tester.runAsync(() async {
      await vault.storage.createDirectory('boards');
      await vault.storage.writeText(boardPath('project-wb'), legacy);
      await writeBoard(
        vault.storage,
        const Board(
          id: 'project',
          title: 'Project',
          scopeEntity: 'project',
          extra: {'future': 'preserved'},
        ),
      );
    });
    Future<void> poll(bool Function() ready) async {
      for (var i = 0; i < 500 && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      final switches = find.byType(SegmentedButton<String>);
      final selected = switches.evaluate().isEmpty
          ? null
          : tester.widget<SegmentedButton<String>>(switches).selected;
      expect(
        ready(),
        isTrue,
        reason: 'Board view did not become ready; selected: $selected',
      );
    }

    await tester.pumpWidget(
      MaterialApp(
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
    bool switchReady() {
      final switches = find.byType(SegmentedButton<String>);
      return switches.evaluate().isNotEmpty &&
          tester.widget<SegmentedButton<String>>(switches).onSelectionChanged !=
              null;
    }

    await poll(switchReady);
    await tester.tap(find.byTooltip('Whiteboard'));
    await tester.pump();
    await poll(
      () => find.byKey(const ValueKey('board-card-old')).evaluate().isNotEmpty,
    );
    Board? saved;
    for (var i = 0; i < 500; i++) {
      saved = await tester.runAsync<Board?>(
        () => readBoard(vault.storage, 'project'),
      );
      if (saved?.layout == 'free') break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(saved?.schema, 2);
    expect(saved?.layout, 'free');
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board-card-old'))),
    );
    await gesture.moveBy(const Offset(20, 20));
    await gesture.moveBy(const Offset(40, 40));
    await gesture.moveBy(const Offset(40, 40));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 500; i++) {
      saved = await tester.runAsync<Board?>(
        () => readBoard(vault.storage, 'project'),
      );
      if (saved?.cards.isNotEmpty == true && saved!.cards.single.x != 30) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(saved?.cards.single.id, 'old');
    expect(saved?.extra['future'], 'preserved');
    expect(
      await tester.runAsync(
        () => vault.storage.readText(boardPath('project-wb')),
      ),
      legacy,
    );
    // Tree is no longer a board view; the whiteboard adds contained pages.
    expect(find.text('Tree'), findsNothing);
    // At 800 dp the bar has no room for it: it is under More.
    await tester.tap(find.byTooltip('More').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('board-add-contents')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('switching to Whiteboard with no board file writes nothing '
      '(W66.C3b)', (tester) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('unified-board-nofile'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    const entity = NoteRef(
      id: 'place',
      path: 'place.typ',
      title: 'Place',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'place.typ': entity},
      backlinksByTarget: {},
    );
    await tester.pumpWidget(
      MaterialApp(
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
    for (var i = 0; i < 500; i++) {
      final switches = find.byType(SegmentedButton<String>);
      if (switches.evaluate().isNotEmpty &&
          tester.widget<SegmentedButton<String>>(switches).onSelectionChanged !=
              null) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.tap(find.byTooltip('Whiteboard'));
    await settleUntil(tester, () {
      final switches = tester.widget<SegmentedButton<String>>(
        find.byType(SegmentedButton<String>),
      );
      return switches.selected.contains('free') &&
          switches.onSelectionChanged != null;
    });
    // Nothing may be written, so no state marks the end: a short fixed wait,
    // which also moves the clock past the save timer.
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    final saved = await tester.runAsync<Board?>(
      () => readBoard(vault.storage, 'place'),
    );
    expect(saved, isNull);
  });

  testWidgets('Back asks when the whiteboard could not be saved', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('unified-board-readonly'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    const entity = NoteRef(
      id: 'place',
      path: 'place.typ',
      title: 'Place',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'place.typ': entity},
      backlinksByTarget: {},
    );
    final storage = Vault(dir).storage;
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(
          id: 'place',
          title: 'Place',
          layout: 'free',
          extra: {'legacy_canvas_migrated': true},
          cards: [
            BoardCard(id: 'one', type: 'text', text: 'One', x: 30, y: 30),
          ],
        ),
      ),
    );
    Future<void> openBoard(Vault vault) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => UnifiedBoard(
                    entity: entity,
                    vault: vault,
                    index: index,
                    setStatus: (_, _) async {},
                    mutateNote: (_, _) async => false,
                    refreshIndex: () async => index,
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      final card = find.byKey(const ValueKey('board-card-one'));
      await settleUntil(tester, () => card.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(card));
      await gesture.moveBy(const Offset(50, 50));
      await gesture.moveBy(const Offset(50, 50));
      await gesture.up();
      await tester.pump();
    }

    await openBoard(Vault.withStorage(ReadOnlyVaultStorage(storage)));
    await tester.tap(find.byType(BackButton));
    await settleUntil(tester, () => find.text('Stay').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(find.byType(UnifiedBoard), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settleUntil(
      tester,
      () => find.text('Leave without saving').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave without saving'));
    await tester.pumpAndSettle();
    expect(find.byType(UnifiedBoard), findsNothing);

    final vault = Vault(dir);
    await openBoard(vault);
    await tester.tap(find.byType(BackButton));
    await settleUntil(
      tester,
      () => find.byType(UnifiedBoard).evaluate().isEmpty,
    );
    final saved = await tester.runAsync(() => readBoard(storage, 'place'));
    expect(saved!.cards.single.x, greaterThan(30));
    // A moved card often keeps the file's size: without the mark, sync can
    // take a save in the same second for no change.
    expect(vault.pendingSyncWrites, contains(boardPath('place')));
  });
}
