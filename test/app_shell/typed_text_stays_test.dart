import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show VaultIndex, scanNote;
import 'package:anthorum/exit_request.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart' show Vault;
import 'package:anthorum/vault_registry.dart' show VaultEntry;
import 'package:anthorum/widgets/entity_header.dart' show leaveOpenDetail;
import 'package:anthorum_core/project_vault.dart' show ownVaultField;
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import 'support/home.dart';

/// Holds the last kept text, without a file.
class _Kept extends UnsavedTextStore {
  _Kept() : super(Directory('unused'));

  String? text;

  @override
  void keep(String vaultId, UnsavedText page) => text = page.text;

  @override
  void drop(String vaultId, String path) {}
}

void main() {
  testWidgets('what was typed in Source is there after Preview and Edit', (
    tester,
  ) async {
    final (home, _) = await openJournal(tester, days: {0: 'Morning'});
    await setViewMode(tester, 'Source');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.controller == home.sourceController,
      ),
      'Morning, typed in the source',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await setViewMode(tester, 'Preview');
    await tester.pump(const Duration(milliseconds: 500));
    await setViewMode(tester, 'Edit');
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('typed in the source'));
    await tester.pump(const Duration(seconds: 1));
  });

  for (final close in [false, true]) {
    testWidgets(
      close
          ? 'a detail typed in stays when Details is hidden'
          : 'a detail typed in stays on its page when another opens',
      (tester) async {
        String page(String id) =>
            '#import "/_system/anthorum.typ" as anthorum\n\n'
            '#show: anthorum.note.with(id: "$id", title: "Title $id", '
            'kind: "person", properties: ("city": "Porto"))\n\nHello\n';
        final (home, storage) = await openJournal(tester, days: {0: 'A day.'});
        // The open or closed Details are kept by page id.
        final ids = ['typed-a-$close', 'typed-b-$close'];
        for (final id in ids) {
          await storage.writeText('notes/$id.typ', page(id));
        }
        home.workspace.index = VaultIndex(
          notesByPath: {
            for (final id in ids)
              'notes/$id.typ': scanNote('notes/$id.typ', page(id)),
          },
          backlinksByTarget: const {},
        );
        Future<void> open(String id) async {
          home.workspace.replaceNote('notes/$id.typ', page(id));
          home.mode = 'normal';
          home.primaryDestination = 0;
          home.workspace.notifyListeners();
          await tester.pumpAndSettle();
        }

        for (final id in ids.reversed) {
          await open(id);
          await tester.tap(find.byKey(const Key('entity-details-toggle')));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Porto'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('property-edit')), 'Faro');
        if (close) {
          await tester.tap(find.byKey(const Key('entity-details-toggle')));
          await tester.pumpAndSettle();
        } else {
          await open(ids.last);
          expect(find.byKey(const Key('property-edit')), findsNothing);
        }
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        await home.workspace.save(syncAfter: false);
        final [a, b] = [
          for (final id in ids) await storage.readText('notes/$id.typ'),
        ];
        expect(a, contains('"Faro"'));
        expect(b, page(ids.last));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  String page(String id, String kind) =>
      '#import "/_system/anthorum.typ" as anthorum\n\n'
      '#show: anthorum.note.with(id: "$id", title: "Title $id", '
      'kind: "$kind", properties: ("city": "Porto"))\n\nHello\n';

  /// Opens `notes/[id].typ` with "Faro" typed in its city, or `example/two` in
  /// the GitHub address, and not confirmed.
  Future<(dynamic, MemoryVaultStorage)> typing(
    WidgetTester tester,
    String id, {
    bool github = false,
  }) async {
    final (home, storage) = await openJournal(tester, days: {0: 'A day.'});
    final path = 'notes/$id.typ';
    final text = page(id, github ? 'project' : 'person');
    await storage.writeText(path, text);
    home.workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, text)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(path, text);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-details-toggle')));
    await tester.pumpAndSettle();
    if (github) {
      await tester.enterText(
        find.widgetWithText(TextField, 'GitHub address'),
        'example/two',
      );
    } else {
      await tester.tap(find.text('Porto'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('property-edit')), 'Faro');
    }
    await tester.pump();
    return (home, storage);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  for (final known in [true, false]) {
    testWidgets(
      known
          ? 'a detail typed in goes to the new path of a renamed page'
          : 'a detail typed in goes to a page renamed on another device',
      (tester) async {
        final id = 'renamed-$known', next = 'notes/new-$known.typ';
        final (home, storage) = await typing(tester, id);
        final text = page(id, 'person');
        await storage.writeText(next, text);
        await storage.delete('notes/$id.typ');
        if (known) {
          home.workspace.index = VaultIndex(
            notesByPath: {next: scanNote(next, text)},
            backlinksByTarget: const {},
          );
          home.workspace.replaceNote(next, text);
        } else {
          home.workspace.replaceNote('daily/2026/01/2026-01-01.typ', 'Old.');
        }
        home.workspace.notifyListeners();
        await settle(tester);
        await home.workspace.save(syncAfter: false);
        expect(await storage.readText(next), contains('"Faro"'));
        expect(await storage.exists('notes/$id.typ'), isFalse);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('a detail of a page deleted meanwhile is not lost in silence', (
    tester,
  ) async {
    final (home, storage) = await typing(tester, 'deleted-page');
    await storage.delete('notes/deleted-page.typ');
    home.workspace.replaceNote('daily/2026/01/2026-01-01.typ', 'Old.');
    home.workspace.notifyListeners();
    await settle(tester);
    expect(find.textContaining('it was deleted'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final github in [false, true]) {
    testWidgets(
      '${github ? 'a GitHub address' : 'a detail'} typed in never goes to '
      'another vault, and that is said',
      (tester) async {
        final id = 'vault-$github', path = 'notes/$id.typ';
        final (home, _) = await typing(tester, id, github: github);
        final text = page(id, github ? 'project' : 'person');
        final other = MemoryVaultStorage();
        await other.writeText(path, text);
        home.workspace.vault = Vault.withStorage(other);
        home.workspace.replaceNote('daily/2026/01/2026-01-01.typ', 'Old.');
        home.workspace.notifyListeners();
        await settle(tester);
        expect(await other.readText(path), text);
        expect(find.textContaining('the box changed'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('a detail typed in is saved when the app goes out of view', (
    tester,
  ) async {
    final (home, storage) = await typing(tester, 'background');
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    // No frame comes in the background.
    await tester.idle();
    expect(await storage.readText('notes/background.typ'), contains('"Faro"'));
    expect(home.workspace.dirty, isFalse);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('words typed while the folder takes a detail stay with it', (
    tester,
  ) async {
    final (home, storage) = await typing(tester, 'slow-folder');
    final gate = Completer<void>();
    storage.writeGate = gate.future;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final TextEditingController text = home.richController;
    text.value = TextEditingValue(
      text: text.text.replaceFirst('Hello', 'Hello there'),
      selection: const TextSelection.collapsed(offset: 0),
    );
    await tester.pump();
    gate.complete();
    await settle(tester);
    await home.workspace.save(syncAfter: false);
    expect(
      await storage.readText('notes/slow-folder.typ'),
      allOf(contains('"Faro"'), contains('Hello there')),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a detail typed in is kept when the app ends in the background '
      'before the folder answers', (tester) async {
    final (home, storage) = await typing(tester, 'hangs');
    final kept = _Kept();
    home.workspace
      ..entry = const VaultEntry(id: 'v', name: 'V', path: '')
      ..unsavedStore = kept;
    final gate = Completer<void>();
    storage.writeGate = gate.future;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.idle();
    expect(kept.text, contains('"Faro"'));
    gate.complete();
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('two details typed while the folder hangs are both kept when the '
      'app is hidden, and both written', (tester) async {
    final (home, storage) = await typing(tester, 'two-details');
    final kept = _Kept();
    home.workspace
      ..entry = const VaultEntry(id: 'v', name: 'V', path: '')
      ..unsavedStore = kept;
    final gate = Completer<void>();
    storage.writeGate = gate.future;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final Future<bool> second = home.workspace.mutateNote(
      'notes/two-details.typ',
      (String source) => source.replaceFirst('Hello', 'Hello\n#second'),
    );
    await tester.pump();
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.idle();
    final both = allOf(contains('"Faro"'), contains('#second'));
    expect(kept.text, both);
    gate.complete();
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(await second, isTrue);
    expect(await storage.readText('notes/two-details.typ'), both);
    expect(find.textContaining('Could not update'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a change is answered as written when another one follows it '
      'before the folder answers', (tester) async {
    final (home, storage) = await typing(tester, 'answers');
    final gate = Completer<void>();
    storage.writeGate = gate.future;
    Future<bool> add(String word) => home.workspace.mutateNote(
      'notes/answers.typ',
      (String source) => '$source$word\n',
    );
    final first = add('one');
    await tester.pump();
    final second = add('two');
    await tester.pump();
    gate.complete();
    await settle(tester);
    expect([await first, await second], [true, true]);
    expect(await storage.readText('notes/answers.typ'), endsWith('one\ntwo\n'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a page renamed while the folder takes two changes has both', (
    tester,
  ) async {
    final (home, storage) = await typing(tester, 'moves');
    final gate = Completer<void>();
    storage.writeGate = gate.future;
    Future<bool> add(String word) => home.workspace.mutateNote(
      'notes/moves.typ',
      (String source) => '$source$word\n',
    );
    final first = add('one');
    await tester.pump();
    final renamed = home.workspace.renameNote('notes/moves.typ', 'Moved');
    await tester.pump();
    final second = add('two');
    await tester.pump();
    gate.complete();
    await settle(tester);
    expect([await first, await second], [true, true]);
    expect((await renamed).succeeded, isTrue);
    await home.workspace.save(syncAfter: false);
    final String now = home.workspace.note;
    expect(now, isNot('notes/moves.typ'));
    expect(await storage.exists('notes/moves.typ'), isFalse);
    expect(await storage.readText(now), endsWith('one\ntwo\n'));
    expect(home.workspace.syncConflicts, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the page of a project in its own vault takes no details, and a '
      'detail typed before that is not lost in silence', (tester) async {
    final (home, storage) = await typing(tester, 'own-vault');
    const path = 'notes/own-vault.typ';
    final text = page(
      'own-vault',
      'person',
    ).replaceFirst('"city"', '"$ownVaultField": "shed", "city"');
    await storage.writeText(path, text);
    home.workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, text)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(path, text);
    // The field that is open saves before the page is drawn again.
    leaveOpenDetail();
    await settle(tester);
    expect(await storage.readText(path), text);
    expect(find.textContaining('it takes no changes'), findsOneWidget);
    await tester.tap(find.text('Porto'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('property-edit')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a detail whose save fails is not said to be lost', (
    tester,
  ) async {
    final (home, storage) = await typing(tester, 'refused');
    storage.writeGate = Future<void>.error(
      const FileSystemException('No space left on device'),
    )..ignore();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(home.workspace.source, contains('"Faro"'));
    expect(home.workspace.dirty, isTrue);
    expect(find.textContaining('the box changed'), findsNothing);
    storage.writeGate = null;
    await settle(tester);
    await home.workspace.save(syncAfter: false);
    expect(await storage.readText('notes/refused.typ'), contains('"Faro"'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a detail of a renamed page whose save fails is not said to be '
      'lost', (tester) async {
    final (home, storage) = await typing(tester, 'renamed-refused');
    const next = 'notes/renamed-now.typ';
    final text = page('renamed-refused', 'person');
    await storage.writeText(next, text);
    await storage.delete('notes/renamed-refused.typ');
    home.workspace.index = VaultIndex(
      notesByPath: {next: scanNote(next, text)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(next, text);
    storage.writeGate = Future<void>.error(
      const FileSystemException('No space left on device'),
    )..ignore();
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(home.workspace.source, contains('"Faro"'));
    expect(home.workspace.dirty, isTrue);
    expect(find.textContaining('the box changed'), findsNothing);
    storage.writeGate = null;
    await settle(tester);
    await home.workspace.save(syncAfter: false);
    expect(await storage.readText(next), contains('"Faro"'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a detail emptied to paste from another app is still there after it',
    (tester) async {
      final (home, storage) = await typing(tester, 'emptied');
      final field = find.byKey(const Key('property-edit'));
      await tester.enterText(field, '');
      await tester.pump();
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.idle();
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(home.workspace.source, contains('"Porto"'));
      expect(field, findsOneWidget);
      await tester.enterText(field, 'Faro');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      await home.workspace.save(syncAfter: false);
      expect(await storage.readText('notes/emptied.typ'), contains('"Faro"'));
      // Left in the app, an emptied detail goes as before.
      await tester.tap(find.text('Faro'));
      await tester.pumpAndSettle();
      await tester.enterText(field, '');
      leaveOpenDetail();
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);
      expect(home.workspace.source, isNot(contains('city')));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a change back to the saved text is not answered as written '
      'while the folder still holds the one between', (tester) async {
    final (home, storage) = await typing(tester, 'there-and-back');
    Future<bool> write(String from, String to) => home.workspace.mutateNote(
      'notes/there-and-back.typ',
      (String source) => source.replaceFirst(from, to),
    );
    expect(await write('Hello', 'One'), isTrue);
    final gate = Completer<void>();
    storage.writeGate = gate.future;
    final away = write('One', 'Two');
    await tester.pump(const Duration(seconds: 11));
    final back = write('Two', 'One');
    await tester.pump(const Duration(seconds: 11));
    expect([await away, await back], [false, false]);
    gate.complete();
    await settle(tester);
    await home.workspace.save(syncAfter: false);
    expect(await storage.readText('notes/there-and-back.typ'), contains('One'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a detail typed in is saved when the app quits', (tester) async {
    final (home, storage) = await typing(tester, 'quits');
    final before = ExitRequest.endWithin;
    ExitRequest.endWithin = (_) {};
    addTearDown(() => ExitRequest.endWithin = before);
    unawaited((home as WidgetsBindingObserver).didRequestAppExit());
    await settle(tester);
    expect(await storage.readText('notes/quits.typ'), contains('"Faro"'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another table opens over the one on the screen', (tester) async {
    final (home, _) = await openJournal(tester, days: {0: 'Morning'});
    unawaited(home.openEntityKindTableForTesting('person') as Future<void>);
    await tester.pumpAndSettle();
    DatabaseScreen screen() =>
        tester.widget<DatabaseScreen>(find.byType(DatabaseScreen));
    expect(screen().kind, 'person');
    unawaited(home.openEntityKindTableForTesting('place') as Future<void>);
    await tester.pumpAndSettle();
    expect(screen().kind, 'place');
    await tester.pumpWidget(const SizedBox());
  });
}
