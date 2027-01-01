import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/incoming_writes.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum/screenshot_events.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';

/// Refuses or breaks the write of chosen pages.
class _Workspace extends WorkspaceController {
  _Workspace(Future<AnthorumDatabase> database)
    : super(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: database,
      );

  bool Function(String path) refuse = (_) => false;
  bool breaks = false;

  @override
  Future<bool> mutateNote(
    String path,
    String Function(String) transform, {
    String? program,
  }) {
    if (!refuse(path)) return super.mutateNote(path, transform);
    if (breaks) return Future.error(StateError('disk'));
    return Future.value(false);
  }
}

NoteRef _note(String path, {String id = 'clip', String kind = 'article'}) =>
    NoteRef(
      id: id,
      path: path,
      title: 'Clip',
      kind: kind,
      outgoingLinks: const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Workspace workspace;
  late LocalVaultStorage storage;
  const clip = 'articles/Clip.typ';
  const source =
      '#show: tylog.note.with(id: "clip", title: "Clip", kind: "article")\n\nText\n';

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('incoming-kept-');
    storage = LocalVaultStorage(root);
    final database = AnthorumDatabase(NativeDatabase.memory());
    workspace = _Workspace(Future.value(database));
    await workspace.openVault(
      VaultEntry(id: 'kept', name: 'Kept', path: root.path),
      storage: storage,
    );
    for (var i = 0; workspace.index == null && i < 400; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(workspace.index, isNotNull);
    await storage.createDirectory('articles');
    await storage.writeText(clip, source);
    addTearDown(() async {
      workspace.dispose();
      await database.close();
      await deleteTempDir(root);
    });
  });

  test('a refused or broken write is not a decision', () async {
    for (final breaks in [false, true]) {
      workspace
        ..breaks = breaks
        ..refuse = (_) => true;
      for (final action in ['added-to-today', 'scheduled', 'dismissed']) {
        expect(
          await writeIncoming(workspace, _note(clip), action, '2026-03-04'),
          isFalse,
          reason: '$action, breaks: $breaks',
        );
      }
      for (final kind in ['task', 'alias']) {
        expect(
          await writeAudioProposal(
            workspace,
            AudioProposal('p', clip, 'Call the theatre', kind, null),
            _note('notes/Voice.typ', id: 'voice', kind: 'audio'),
          ),
          isFalse,
        );
      }
    }
    expect(await storage.readText(clip), source);
  });

  test('asking again after a half write links the item once', () async {
    workspace.refuse = (path) => path == clip;
    Future<bool> add() =>
        writeIncoming(workspace, _note(clip), 'added-to-today', '2026-03-04');
    expect(await add(), isFalse);
    workspace.refuse = (_) => false;
    expect(await add(), isTrue);
    final day = await workspace.ensureTodayNote(DateTime(2026, 3, 4));
    final text = await storage.readText(day);
    expect('ref-note("clip")'.allMatches(text), hasLength(1));
    expect(await storage.readText(clip), contains('acted'));
  });

  test('a lab item tried twice makes one page', () async {
    final lab = _note('olt:7', id: 'olt-7', kind: 'event');
    workspace.refuse = (path) => path.contains('Clip');
    Future<bool> add() =>
        writeIncoming(workspace, lab, 'added-to-today', '2026-03-04');
    expect(await add(), isFalse);
    workspace.refuse = (_) => false;
    expect(await add(), isTrue);
    final pages = [
      await storage.exists('notes/Clip.typ'),
      await storage.exists('notes/Clip (2).typ'),
    ];
    expect(pages, [true, false]);
    expect(await storage.readText('notes/Clip.typ'), contains('openlabtwin'));
  });

  test('a remembered path never leads to a page of another id', () async {
    final lab = _note('olt:7', id: 'olt-7', kind: 'event');
    const mine =
        '#show: tylog.note.with(id: "mine", title: "Mine")\n\nMy words\n';
    await storage.writeText('notes/Mine.typ', mine);
    workspace.recentNotePaths['olt-7'] = 'notes/Mine.typ';
    expect(
      await writeIncoming(workspace, lab, 'added-to-today', '2026-03-04'),
      isTrue,
    );
    expect(await storage.readText('notes/Mine.typ'), mine);
    expect(await storage.readText('notes/Clip.typ'), contains('olt-7'));

    // Another vault knows nothing of them.
    final other = await Directory.systemTemp.createTemp('incoming-other-');
    addTearDown(() => deleteTempDir(other));
    await workspace.openVault(
      VaultEntry(id: 'other', name: 'Other', path: other.path),
      storage: LocalVaultStorage(other),
    );
    expect(workspace.recentNotePaths, isEmpty);
  });

  test(
    'a dated screenshot retries only its decision, including after restart',
    () async {
      const proposal = AudioProposal(
        'screenshot:clip:agenda:0',
        clip,
        'Visit the theatre',
        'agenda',
        '2026-03-04',
        source: 'screenshot',
      );
      final shot = _note(clip, kind: 'screenshot');
      Future<void> accept() async {
        expect(await writeAudioProposal(workspace, proposal, shot), isTrue);
        await afterPageWrite(
          Future<void>.error(StateError('ledger unavailable')),
        );
      }

      await expectLater(accept(), throwsA(isA<DecisionNotRecorded>()));
      final event = screenshotEvent(
        proposal,
        date: proposal.date!,
        from: shot.id,
      );
      final original = await storage.readText(event.path);
      await storage.writeText(event.path, '$original\nUser addition\n');
      await expectLater(accept(), throwsA(isA<DecisionNotRecorded>()));
      // A restart has no recent paths or index to help find the event.
      workspace.recentNotePaths.clear();
      workspace.dispose();
      final database = AnthorumDatabase(NativeDatabase.memory());
      workspace = _Workspace(Future.value(database));
      addTearDown(database.close);
      await workspace.openVault(
        VaultEntry(id: 'kept', name: 'Kept', path: storage.syncIdentity),
        storage: storage,
      );
      expect(await writeAudioProposal(workspace, proposal, shot), isTrue);
      await afterPageWrite(Future<void>.value());
      final pages = (await storage.list(
        path: 'events',
        recursive: true,
      )).where((entry) => entry.path.endsWith('.typ')).toList();
      expect(pages.map((entry) => entry.path), [event.path]);
      expect(await storage.readText(event.path), '$original\nUser addition\n');
    },
  );

  test('undo unlinks the new link beside a line that had one already', () {
    const linked = 'Met #tylog.ref-note("ana")[Ana]';
    const plain = 'Met Ana';
    const before = '$linked\nand\n$plain\n';
    for (final added in ['', 'Typed since\n']) {
      expect(
        withoutNewLinks('$added$linked\nand\n$linked\n', before, 'ana'),
        '$added$before',
      );
    }
    // Nothing new: both stay.
    expect(withoutNewLinks(before, before, 'ana'), before);
    expect(
      withoutNewLinks('$linked\n$linked\n', '$linked\n$linked\n$plain', 'ana'),
      '$linked\n$linked\n',
    );
  });

  test('an accepted task is written', () async {
    expect(
      await writeAudioProposal(
        workspace,
        const AudioProposal('p', clip, 'Call the theatre', 'task', null),
        _note('notes/Voice.typ', id: 'voice', kind: 'audio'),
      ),
      isTrue,
    );
    expect(await storage.readText(clip), contains('Call the theatre'));
  });
}
