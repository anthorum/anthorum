// What a person who may only read a shared vault is told, and that nothing of
// theirs is lost in it.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/app_mobile/audio_flow.dart';
import 'package:anthorum/app_mobile/document_flow.dart';
import 'package:anthorum/audio_note_writes.dart';
import 'package:anthorum/widgets/work_surface.dart' show LibraryView;
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupRole,
        GroupSpace,
        NoteRef,
        VaultIndex,
        createGroupSpace,
        scanNote,
        writeGroupMe;
import 'package:anthorum_ui/error_text.dart' show ReadsOnlyVault;
import 'package:anthorum_ui/vault_storage.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/journal_vault.dart';
import '../support/memory_vault.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// Makes [storage] a shared vault that Ana only reads, open on her device.
Future<void> _anaReads(VaultStorage storage) async {
  await createGroupSpace(
    storage,
    const GroupSpace(
      id: 'trip-1',
      name: 'Trip',
      rolesAt: 1,
      members: [
        GroupMember(
          id: 'teo',
          name: 'Teo',
          role: GroupRole.owner,
          knowsRoles: true,
        ),
        GroupMember(
          id: 'ana',
          name: 'Ana',
          role: GroupRole.read,
          knowsRoles: true,
        ),
      ],
    ),
  );
  await writeGroupMe(storage, 'ana');
}

class _DocumentHost implements DocumentHost {
  _DocumentHost(this.home);
  final FlowHost home;
  @override
  BuildContext get context => home.context;
  @override
  WorkspaceController get workspace => home.workspace;
  @override
  bool get mounted => true;
  @override
  bool get dirty => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const reads = WorkspaceController.readsOnlyLine;

  testWidgets('a shared text is kept until a vault of their own is open', (
    tester,
  ) async {
    const channel = MethodChannel('org.anthorum.app/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final (home, storage) = await openJournal(tester, days: {0: 'A day.'});
    home.workspace.groupReadOnly = true;
    final calls = <String>[];
    var pending = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add([call.method, ?call.arguments].join(' '));
      if (call.method != 'getPendingShare' || !pending) return null;
      pending = false;
      return {'text': 'Ferry at nine'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    void tell() => unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      ),
    );

    tell();
    await tester.pumpAndSettle();
    expect(find.text('Add to today'), findsNothing);
    expect(find.textContaining('What you shared is kept'), findsOneWidget);
    expect(calls, ['getPendingShare', 'keepShare share-0', 'getPendingShare']);
    expect(home.richController.text, isNot(contains('Ferry')));
    await tester.pumpAndSettle(const Duration(seconds: 11));

    home.workspace.groupReadOnly = false;
    tell();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to today'));
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('Ferry at nine'));
    expect(calls.last, 'getPendingShare');
    expect(calls, contains('shareSaved share-0'));
    await home.workspace.save(syncAfter: false);
    expect(await storage.readText(dayPath(daysAgo(0))), contains('Ferry'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a kept share is offered as soon as the role is given back', (
    tester,
  ) async {
    const channel = MethodChannel('org.anthorum.app/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final (home, _) = await openJournal(tester, days: {0: 'A day.'});
    home.workspace.groupReadOnly = true;
    var pending = true;
    Completer<void>? answer;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'getPendingShare') return null;
      if (!pending) {
        await answer?.future;
        return null;
      }
      pending = false;
      return {'text': 'Ferry at nine'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    void tell() => unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      ),
    );
    void role({required bool reads}) => home.workspace
      ..groupReadOnly = reads
      ..notifyListeners();

    tell();
    await tester.pumpAndSettle();
    expect(find.textContaining('What you shared is kept'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 11));
    role(reads: false);
    await tester.pumpAndSettle();
    expect(find.text('Add to today'), findsOneWidget);
    // Read again, with the question open: kept once more.
    role(reads: true);
    await tester.tap(find.text('Add to today'));
    answer = Completer();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Given back while the phone is still asked for the next share.
    role(reads: false);
    await tester.pump();
    answer.complete();
    role(reads: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to today'));
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('Ferry at nine'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a text for today is kept when the role comes while it is added',
    (tester) async {
      const channel = MethodChannel('org.anthorum.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      final (home, _) = await openJournal(tester, days: {0: 'A day.'});
      final calls = <String>[];
      var pending = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add([call.method, ?call.arguments].join(' '));
        if (call.method != 'getPendingShare' || !pending) return null;
        pending = false;
        return {'text': 'Ferry at nine'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      unawaited(
        messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('shareAvailable'),
          ),
          (_) {},
        ),
      );
      await tester.pumpAndSettle();
      // The line with the time is there, the text is not yet.
      home.richController.addListener(
        () => home.workspace.groupReadOnly = true,
      );
      await tester.tap(find.text('Add to today'));
      await tester.pumpAndSettle();
      expect(find.textContaining('What you shared is kept'), findsOneWidget);
      expect(home.richController.text, isNot(contains('Ferry')));
      expect(calls, [
        'getPendingShare',
        'keepShare share-0',
        'getPendingShare',
      ]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the details of a page say so and stay as they are', (
    tester,
  ) async {
    const path = 'notes/ana.typ';
    const page =
        '#import "/_system/anthorum.typ" as anthorum\n\n'
        '#show: anthorum.note.with(id: "ana-reader", title: "Ana Example", '
        'kind: "person", properties: ("email": "ana@example.org"))\n\nHello\n';
    final (home, storage) = await openJournal(tester, days: {0: 'A day.'});
    await storage.writeText(path, page);
    home.workspace
      ..groupReadOnly = true
      ..index = VaultIndex(
        notesByPath: {path: scanNote(path, page)},
        backlinksByTarget: const {},
      );
    home.workspace.replaceNote(path, page);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-details-toggle')));
    await tester.pumpAndSettle();
    expect(find.byTooltip(reads), findsWidgets);
    expect(find.text('+ Add detail'), findsNothing);
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('entity-add-picture')), findsNothing);
    await tester.tap(find.byKey(const Key('entity-edit-details')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(SnackBar, reads), findsOneWidget);
    expect(await storage.readText(path), page);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a trip of others is not deleted from the Library', (
    tester,
  ) async {
    final (home, _) = await openJournal(tester, days: {0: 'A day.'});
    home.workspace.groupReadOnly = true;
    home.mode = 'library';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    tester.widget<LibraryView>(find.byType(LibraryView)).onDeleteThing!(
      const NoteRef(
        id: 'islands',
        path: 'notes/islands.typ',
        title: 'Islands',
        kind: 'trip',
        outgoingLinks: [],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SnackBar, reads), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('New page says so before it asks for a title', (tester) async {
    final (home, storage) = await openJournal(tester, days: {0: 'A day.'});
    home.workspace.groupReadOnly = true;
    final before = (await storage.list(recursive: true)).length;
    home.mode = 'library';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    tester.widget<LibraryView>(find.byType(LibraryView)).onCreateNote('note');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(SnackBar, reads), findsOneWidget);
    await expectLater(
      home.workspace.createPage('Harbour'),
      throwsA(isA<ReadsOnlyVault>()),
    );
    expect(await storage.list(recursive: true), hasLength(before));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('New document says so and writes nothing', (tester) async {
    final storage = MemoryVault();
    final workspace = StillWorkspace(storage);
    addTearDown(workspace.dispose);
    await _anaReads(storage);
    await workspace.reloadGroupRole();
    final host = await flowHost(tester, workspace);
    final before = storage.files.length;
    unawaited(DocumentFlow(_DocumentHost(host)).newDocument());
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SnackBar, reads), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(storage.files, hasLength(before));
  });

  testWidgets('no recording is made or half written', (tester) async {
    final storage = MemoryVault();
    final workspace = StillWorkspace(storage);
    addTearDown(workspace.dispose);
    await _anaReads(storage);
    await workspace.reloadGroupRole();
    final host = await flowHost(tester, workspace);
    final audio = AudioFlow(host);

    await tester.runAsync(audio.recordAudioNote);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SnackBar, reads), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    await expectLater(
      writeAudioNote(
        workspace,
        workspace.vault!,
        audioNotePlace(DateTime(2026, 12, 3, 9), 'wav'),
        bytes: Uint8List(4),
      ),
      throwsA(isA<ReadsOnlyVault>()),
    );
    expect(storage.files.keys.where((p) => p.startsWith('assets/')), isEmpty);
  });

  testWidgets('a recording left by an earlier start waits', (tester) async {
    final storage = MemoryVault();
    final workspace = StillWorkspace(storage);
    addTearDown(workspace.dispose);
    // The role is not known yet when a vault has just opened.
    await _anaReads(storage);
    final host = await flowHost(tester, workspace);
    await tester.runAsync(() async {
      final support = await Directory.systemTemp.createTemp('left-takes-');
      addTearDown(() => deleteTempDir(support));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => support.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final vaultId = sha1.convert('v'.codeUnits).toString().substring(0, 12);
      final left = File('${support.path}/recordings/$vaultId-1-1000000.part');
      await left.parent.create();
      // One second of silence as the recorder keeps it.
      await left.writeAsBytes(wavOfSilence());
      await AudioFlow(host).saveLeftTakes();
      expect(left.existsSync(), isTrue);
      expect(host.failures, isEmpty);
    });
    await settleUntil(tester, () => true);
    expect(find.byType(SnackBar), findsNothing);
    expect(storage.files.keys.where((p) => p.startsWith('assets/')), isEmpty);
  });
}

Uint8List wavOfSilence() {
  const rate = 8000;
  final data = ByteData(44 + rate * 2);
  void word(int at, String text) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(at + i, text.codeUnitAt(i));
    }
  }

  word(0, 'RIFF');
  data.setUint32(4, 36 + rate * 2, Endian.little);
  word(8, 'WAVE');
  word(12, 'fmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  word(36, 'data');
  data.setUint32(40, rate * 2, Endian.little);
  return data.buffer.asUint8List();
}
