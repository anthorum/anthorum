import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        Board,
        boardPath,
        extensionSettingsPath,
        ontologyDir,
        readBoard,
        writeBoard;
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import '../support/main_places.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

NoteRef _page(
  String id,
  String title, {
  String kind = 'note',
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  properties: properties,
  outgoingLinks: const [],
);

VaultIndex _indexOf(
  Iterable<NoteRef> notes, {
  List<TaskRef> tasks = const [],
}) => VaultIndex(
  notesByPath: {for (final note in notes) note.path: note},
  backlinksByTarget: const {},
  tasks: tasks,
);

/// Reads of the kinds wait for [gate], as on a slow phone.
class _SlowKindsStorage extends MemoryVaultStorage {
  final gate = Completer<void>();

  @override
  Future<bool> exists(String path) async {
    if (path.startsWith(ontologyDir)) await gate.future;
    return super.exists(path);
  }
}

void main() {
  testWidgets('a vault switch clears the Library filter and chip', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('anthorum-switch-'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final (home, _) = await openJournal(tester, days: {0: 'Walk.\n'});
    const harbour = VaultEntry(id: 'harbour', name: 'Harbour', path: '/a');
    const garden = VaultEntry(id: 'garden', name: 'Garden', path: '/b');
    final registry = VaultRegistry(
      File('${dir.path}/vaults.json'),
      [harbour, garden],
      harbour.id,
      shelfPrefs: {
        listViewPref('notes'): jsonEncode(
          const DatabaseView(
            id: 'all',
            name: 'All',
            filter: FilterCondition('kind', FilterOp.equals, 'People'),
          ).toJson(),
        ),
      },
    );
    home.vaultRegistry = registry;
    home.workspace.index = _indexOf([
      _page('mara', 'Mara Voss', kind: 'person'),
      _page('plan', 'Harbour plan'),
    ]);
    home.workspace.notifyListeners();
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    expect(find.text('Mara Voss'), findsOneWidget);
    expect(find.text('Harbour plan'), findsNothing);
    final chip = find.widgetWithText(ChoiceChip, 'People · 1');
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    // The chip's own save is still in the queue, on the test's clock.
    var switched = false;
    unawaited(registry.select(garden).then((_) => switched = true));
    await settleUntil(tester, () => switched);
    home.workspace.vault = Vault.withStorage(MemoryVaultStorage());
    home.workspace.index = _indexOf([_page('seeds', 'Seed list')]);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Seed list'), findsOneWidget);
    expect(find.text('Nothing matches'), findsNothing);
    expect(
      registry.shelfPrefs[listViewPref('notes')],
      isNot(contains('filter')),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Back from a page of the family tree returns to the tree', (
    tester,
  ) async {
    final (home, storage) = await openJournal(tester, days: {0: 'Walk.\n'});
    final people = [
      _page(
        'mara',
        'Mara Voss',
        kind: 'person',
        properties: {'parents': '[[otto|Otto Voss]]'},
      ),
      _page('otto', 'Otto Voss', kind: 'person'),
    ];
    for (final person in people) {
      await storage.writeText(
        person.path,
        '#show: tylog.note.with(id: "${person.id}", '
        'title: "${person.title}", kind: "person")\n',
      );
    }
    home.workspace.index = _indexOf(people);
    home.workspace.enabledExtensions.value = {'family'};
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    // From Search, where Back used to end.
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await tester.tap(mainPlace('More').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Family tree'));
    await tester.pumpAndSettle();
    expect(find.byType(Whiteboard), findsOneWidget);

    await tester.tap(find.text('Otto Voss').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open selected card'));
    await tester.pumpAndSettle();
    expect(find.byType(Whiteboard), findsNothing);
    expect(home.note, 'notes/otto.typ');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(Whiteboard), findsOneWidget);
    // And from the tree to where it was opened.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(Whiteboard), findsNothing);
    expect(home.primaryDestination, 3);
    await tester.pumpWidget(const SizedBox());
  }, tags: 'extension');

  testWidgets('More > Family tree shows a relative added later and leaves the '
      "person's own board alone", (tester) async {
    final (home, storage) = await openJournal(tester, days: {0: 'Walk.\n'});
    final mara = _page(
      'mara',
      'Mara Voss',
      kind: 'person',
      properties: {'parents': '[[otto|Otto Voss]]'},
    );
    final otto = _page('otto', 'Otto Voss', kind: 'person');
    home.workspace.enabledExtensions.value = {'family'};
    Future<void> openTree(List<NoteRef> people) async {
      home.workspace.index = _indexOf(people);
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      await tester.tap(mainPlace('More').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Family tree'));
      await tester.pumpAndSettle();
      expect(find.byType(Whiteboard), findsOneWidget);
    }

    await openTree([mara, otto]);
    expect(await storage.exists(boardPath('mara')), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // What an earlier version left: its one-time copy, with a card moved.
    final tree = (await readBoard(storage, 'family-mara'))!;
    final copy = Board.fromJson({
      ...tree.toJson(),
      'id': 'mara',
    }).moveCard('otto', 8, 8);
    await writeBoard(storage, copy);
    final before = await storage.readText(boardPath('mara'));

    await openTree([
      _page(
        'mara',
        'Mara Voss',
        kind: 'person',
        properties: {'parents': '[[otto|Otto Voss]], [[ida|Ida Voss]]'},
      ),
      otto,
      _page('ida', 'Ida Voss', kind: 'person'),
    ]);
    expect(find.text('Ida Voss'), findsOneWidget);
    expect(await storage.readText(boardPath('mara')), before);
    await tester.pumpWidget(const SizedBox());
  }, tags: 'extension');

  testWidgets('Back from a page of a board opened by its own page returns to '
      'the board', (tester) async {
    final (home, storage) = await openJournal(tester, days: {0: 'Walk.\n'});
    final pages = [
      _page('garden', 'Garden', kind: 'project'),
      _page('seeds', 'Seed list'),
    ];
    for (final page in pages) {
      await storage.writeText(
        page.path,
        '#show: tylog.note.with(id: "${page.id}", '
        'title: "${page.title}", kind: "${page.kind}")\n',
      );
    }
    home.workspace.index = _indexOf(pages);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garden').hitTestable().first);
    await tester.pumpAndSettle();
    expect(home.note, 'notes/garden.typ');
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-board-button')));
    await tester.pumpAndSettle();
    final board = find.byType(UnifiedBoard);
    // As a card does: the board closes, then its page opens.
    final open = tester.widget<UnifiedBoard>(board).onOpenPath!;
    Navigator.of(tester.element(board)).pop();
    open('notes/seeds.typ');
    await tester.pumpAndSettle();
    expect(home.note, 'notes/seeds.typ');
    expect(board, findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(board, findsOneWidget);
    expect(tester.widget<UnifiedBoard>(board).entity.id, 'garden');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(board, findsNothing);
    expect(home.note, 'notes/garden.typ');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('More opened before the vault gets Family tree when it opens', (
    tester,
  ) async {
    final (home, storage) = await openJournal(tester, days: {0: 'Walk.\n'});
    home.workspace.enabledExtensions.value = {'family'};
    home.workspace.vault = null;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(mainPlace('More'));
    await tester.pumpAndSettle();
    expect(find.text('Family tree'), findsNothing);

    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Family tree'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, tags: 'extension');

  testWidgets('More shows Family tree before the kinds are read', (
    tester,
  ) async {
    final (home, _) = await openJournal(tester, days: {0: 'Walk.\n'});
    final storage = _SlowKindsStorage();
    await storage.writeText(
      extensionSettingsPath,
      jsonEncode({
        'enabled': {'family': true, 'olt': false},
      }),
    );
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(mainPlace('More'));
    await tester.pumpAndSettle();
    expect(find.text('Family tree'), findsNothing);

    final reading = home.workspace.reloadKindRegistry() as Future<void>;
    await tester.pumpAndSettle();
    expect(storage.gate.isCompleted, isFalse);
    expect(find.text('Family tree'), findsOneWidget);
    storage.gate.complete();
    await tester.runAsync(() => reading);
    await tester.pumpWidget(const SizedBox());
  }, tags: 'extension');

  testWidgets('the timer bar covers neither Agenda nor the Library button', (
    tester,
  ) async {
    final (home, _) = await openJournal(tester, days: {0: 'Walk.\n'});
    final now = DateTime.now();
    home.workspace.index = _indexOf(
      [_page('plan', 'Harbour plan')],
      tasks: [
        TaskRef(
          id: 'paint',
          notePath: 'notes/plan.typ',
          text: 'Paint the boat',
          due: isoDay(now),
          clocked: [
            ClockEntry(
              start: now
                  .toUtc()
                  .subtract(const Duration(minutes: 5))
                  .toIso8601String(),
            ),
          ],
        ),
      ],
    );
    home.workspace.notifyListeners();
    final bar = find.byKey(const ValueKey('task-clock-pill'));
    final agenda = find.byKey(const ValueKey('today-dock-agenda'));
    await settleUntil(
      tester,
      () => agenda.evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 100),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(agenda).bottom,
      lessThanOrEqualTo(tester.getRect(bar).top),
    );

    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const ValueKey('library-new'))).bottom,
      lessThanOrEqualTo(tester.getRect(bar).top),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
