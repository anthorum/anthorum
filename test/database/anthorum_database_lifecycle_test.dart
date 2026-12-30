import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum_ui/table/record_peek.dart';
import 'package:anthorum/exit_request.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/storage.dart' show VaultStorageEntry;
import 'package:anthorum/vault_registry.dart';
import '../support/memory_vault.dart';
import '../support/open_page.dart';
import 'package:anthorum/database/anthorum_database.dart';

/// A vault on a folder that stopped answering: no list, no read, no write.
class _StuckVault extends MemoryVault {
  _StuckVault(MemoryVault from) {
    files.addAll(from.files);
  }

  final gate = Completer<void>();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    await gate.future;
    return super.list(path: path, recursive: recursive);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await gate.future;
    return super.writeBytes(path, bytes);
  }
}

void main() {
  testWidgets('HomeScreen opens once and closes its database on dispose', (
    tester,
  ) async {
    final database = AnthorumDatabase(NativeDatabase.memory());
    var opens = 0;
    var closes = 0;
    final closed = Completer<void>();
    final key = GlobalKey();
    Future<AnthorumDatabase> opener() async {
      opens++;
      return database;
    }

    Future<void> closer(AnthorumDatabase value) async {
      closes++;
      await value.close();
      closed.complete();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: key,
          databaseOpener: opener,
          databaseCloser: closer,
          startup: () async {},
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: key,
          databaseOpener: opener,
          databaseCloser: closer,
          startup: () async {},
        ),
      ),
    );
    expect(opens, 1);
    await tester.pumpWidget(const SizedBox());
    await closed.future;
    expect(closes, 1);
  });
  testWidgets('desktop exit awaits database close and closes only once', (
    tester,
  ) async {
    final database = AnthorumDatabase(NativeDatabase.memory());
    final allowClose = Completer<void>();
    var closed = false;
    var closes = 0;
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: key,
          databaseOpener: () async => database,
          databaseCloser: (value) async {
            closes++;
            await allowClose.future;
            await value.close();
            closed = true;
          },
          startup: () async {},
        ),
      ),
    );
    final observer = key.currentState! as WidgetsBindingObserver;
    var exited = false;
    var closedAtExit = false;
    final exit = observer.didRequestAppExit().then((response) {
      closedAtExit = closed;
      exited = true;
      return response;
    });
    final repeatedExit = observer.didRequestAppExit();
    await tester.pump();
    expect(exited, isFalse);
    allowClose.complete();
    await tester.pump();
    expect(await exit, AppExitResponse.exit);
    expect(closedAtExit, isTrue);
    expect(await repeatedExit, AppExitResponse.exit);
    await tester.pumpWidget(const SizedBox());
    expect(closes, 1);
  });

  testWidgets('desktop exit is bounded when database close hangs', (
    tester,
  ) async {
    final database = AnthorumDatabase(NativeDatabase.memory());
    final allowClose = Completer<void>();
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: key,
          databaseOpener: () async => database,
          databaseCloser: (value) async {
            await allowClose.future;
            await value.close();
          },
          startup: () async {},
        ),
      ),
    );
    AppExitResponse? response;
    final exit = (key.currentState! as WidgetsBindingObserver)
        .didRequestAppExit()
        .then((value) => response = value);
    await tester.pump();
    expect(response, isNull);
    await tester.pump(const Duration(seconds: 3));
    await exit;
    expect(response, AppExitResponse.exit);
    allowClose.complete();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop exit first puts the last typing in a safe place', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('anthorum-exit-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final home = await openPage(tester, title: 'Page');
    home.workspace.entry = const VaultEntry(id: 'v', name: 'V', path: '/v');
    home.workspace.unsavedStore = UnsavedTextStore(folder);
    home.richController.value = const TextEditingValue(
      text: 'Some words. The last one',
      selection: TextSelection.collapsed(offset: 24),
    );
    final exit = (home as WidgetsBindingObserver).didRequestAppExit();
    // Before anything is awaited: the vault may be slower than the app's end.
    expect(
      folder.listSync().whereType<File>().single.readAsStringSync(),
      contains('The last one'),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(await exit, AppExitResponse.exit);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop exit ends and keeps the typing while a folder never '
      'answers', (tester) async {
    final kept = Directory.systemTemp.createTempSync('anthorum-exit-');
    addTearDown(() => kept.deleteSync(recursive: true));
    final limits = <Duration>[];
    final before = ExitRequest.endWithin;
    ExitRequest.endWithin = limits.add;
    addTearDown(() => ExitRequest.endWithin = before);
    final home = await openPage(tester, title: 'Page');
    final stuck = _StuckVault(home.workspace.vault.storage as MemoryVault);
    home.workspace.vault = Vault.withStorage(stuck);
    home.workspace.entry = const VaultEntry(id: 'v', name: 'V', path: '/v');
    home.workspace.unsavedStore = UnsavedTextStore(kept);
    home.richController.value = const TextEditingValue(
      text: 'Some words. The last one',
      selection: TextSelection.collapsed(offset: 24),
    );
    AppExitResponse? answer;
    unawaited(
      (home as WidgetsBindingObserver).didRequestAppExit().then(
        (value) => answer = value,
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(answer, isNull);
    expect(limits, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(answer, AppExitResponse.exit);
    // From here the system ends the process, whatever still hangs.
    expect(limits, [const Duration(seconds: 2)]);
    expect(
      kept.listSync().whereType<File>().single.readAsStringSync(),
      contains('The last one'),
    );
    stuck.gate.complete();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refused last save asks before the app quits', (tester) async {
    final limits = <Duration>[];
    final before = ExitRequest.endWithin;
    ExitRequest.endWithin = limits.add;
    addTearDown(() => ExitRequest.endWithin = before);
    final home = await openPage(tester, title: 'Page');
    home.richController.value = const TextEditingValue(
      text: 'Words that find no room',
      selection: TextSelection.collapsed(offset: 23),
    );
    (home.workspace.vault.storage as dynamic).full = true;
    final WidgetsBindingObserver observer = home;

    final first = observer.didRequestAppExit();
    await tester.pumpAndSettle();
    expect(find.text('Quit without saving?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await first, AppExitResponse.cancel);
    expect(limits, isEmpty, reason: 'the app stays open');
    expect((home as dynamic).richController.text, contains('find no room'));

    final second = observer.didRequestAppExit();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quit'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(await second, AppExitResponse.exit);
    expect(limits, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop exit writes what is typed in an open record', (
    tester,
  ) async {
    final home = await openPage(
      tester,
      title: 'Page',
      source: 'Words.\n\n#table(columns: 2, [Name], [Note], [Ann], [old])\n',
    );
    final blockId =
        home.richController.document.blocks
                .firstWhere(
                  (b) =>
                      home.richController
                              .protectedSource(b.id)
                              .contains('#table')
                          as bool,
                )
                .id
            as String;
    final controller = DatabaseController(
      NoteTableSource(
        controller: home.richController,
        blockId: blockId,
        notePath: 'notes/2026-03-04.typ',
      ),
    );
    await controller.load();
    unawaited(
      showRecordPeek(
        home.context as BuildContext,
        controller: controller,
        row: 0,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('old').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'typed value');
    final exit = (home as WidgetsBindingObserver).didRequestAppExit();
    await tester.pump(const Duration(seconds: 3));
    expect(await exit, AppExitResponse.exit);
    expect(
      (home as dynamic).workspace.source as String,
      contains('typed value'),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
