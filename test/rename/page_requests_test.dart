import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/page_requests.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        loadRedirects,
        PageAnswer,
        PageRequest,
        pageRequestsDir,
        parsePageAnswer,
        writePageRequest;

import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';

/// As the real one, also the links: a rename finds the pages to rewrite by them.
class _LinkInspector extends ScanInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async => [
    ...await super.inspect(input),
    for (final link in scanNote(input.path, input.source).outgoingLinks)
      TypstMetadataRecord(
        label: '<tylog-link>',
        value: {'schema': 1, 'entity': 'link', 'target': link},
      ),
  ];
}

/// Says when a page is about to go.
class _Watched extends LocalVaultStorage {
  _Watched(super.root);
  Future<void> Function(String path)? beforeDelete;

  @override
  Future<void> delete(String path) async {
    await beforeDelete?.call(path);
    await super.delete(path);
  }
}

class _Log extends AppLog {
  _Log(this.lines) : super(File('unused'));
  final List<String> lines;

  @override
  Future<void> write(String source, Object error, StackTrace? stack) async =>
      lines.add('$source: $error');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late VaultStorage storage;
  late WorkspaceController workspace;

  Future<void> page(String path, String id, String title, String body) =>
      storage.writeText(
        path,
        replaceNoteHeader(body, NoteMetadataDraft(id: id, title: title)),
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('page-requests-');
    storage = LocalVaultStorage(root);
    await Vault.withStorage(storage).ensureCreated();
    await page('notes/a.typ', 'id-a', 'Alpha', 'Alpha body.\n');
    await page('notes/b.typ', 'id-b', 'Beta', 'Beta body.\n');
    await page(
      'notes/c.typ',
      'id-c',
      'Gamma',
      '#import "/_system/tylog.typ" as tylog\n'
          '#tylog.ref-note("Alpha")[Alpha] and #tylog.ref-note("id-b")[Beta]\n',
    );
    workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _LinkInspector(),
      reconcileTasks: (_) async {},
    );
  });
  tearDown(() async {
    workspace.dispose();
    await deleteTempDir(root);
  });

  Future<void> open() => workspace.openVault(
    VaultEntry(id: 'v', name: 'V', path: root.path),
    storage: storage,
  );

  Future<void> until(bool Function() done) async {
    for (var i = 0; !done() && i < 2000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue);
  }

  Future<File> ask(PageRequest request) => writePageRequest(root, request);

  Future<PageAnswer> answer(File request) async {
    final done = File(request.path.replaceFirst('.json', '.done'));
    await until(done.existsSync);
    return parsePageAnswer(await done.readAsString());
  }

  const rename = PageRequest.rename(
    id: 'id-a',
    path: 'notes/a.typ',
    title: 'Delta',
  );
  const join = PageRequest.join(
    id: 'id-a',
    path: 'notes/a.typ',
    removeId: 'id-b',
    removePath: 'notes/b.typ',
  );

  test('a request left while closed is done at open', () async {
    final request = await ask(rename);
    await open();
    final said = await answer(request);
    expect(said.ok, isTrue, reason: said.message);
    expect(said.path, 'notes/Delta.typ');
    final renamed = scanNote(said.path!, await storage.readText(said.path!));
    expect((renamed.id, renamed.title), ('id-a', 'Delta'));
    expect(
      await storage.readText('notes/c.typ'),
      contains('ref-note("Delta")[Delta]'),
    );
  });

  test('a join keeps both texts, the kept id and the links', () async {
    final request = await ask(join);
    await open();
    final said = await answer(request);
    expect(said.ok, isTrue, reason: said.message);
    final kept = await storage.readText('notes/a.typ');
    expect(scanNote('notes/a.typ', kept).id, 'id-a');
    expect(kept, allOf(contains('Alpha body.'), contains('Beta body.')));
    expect(await storage.exists('notes/b.typ'), isFalse);
    expect(
      await storage.readText('notes/c.typ'),
      contains('ref-note("id-a")[Beta]'),
    );
  });

  test('two requests that arrive at once are both done', () async {
    workspace.watchVaultFolder = true;
    await open();
    await until(() => Directory('${root.path}/$pageRequestsDir').existsSync());
    final requests = await Future.wait([
      ask(
        const PageRequest.rename(
          id: 'id-c',
          path: 'notes/c.typ',
          title: 'Sigma',
        ),
      ),
      ask(join),
    ]);
    for (final request in requests) {
      final said = await answer(request);
      expect(said.ok, isTrue, reason: said.message);
    }
  });

  test('a refusal reaches the answer', () async {
    final request = await ask(
      const PageRequest.rename(id: 'id-a', path: 'notes/a.typ', title: 'Beta'),
    );
    final other = await ask(
      const PageRequest.rename(id: 'id-x', path: 'notes/a.typ', title: 'New'),
    );
    await open();
    final taken = await answer(request);
    expect(taken.ok, isFalse);
    expect(taken.message, contains('already exists'));
    final changed = await answer(other);
    expect(changed.ok, isFalse);
    expect(changed.message, contains('another id'));
  });

  test('a refusal that nobody waits for is in the app log, and kept', () async {
    final logged = <String>[];
    final before = AppLog.instance;
    final log = _Log(logged);
    AppLog.instance = log;
    addTearDown(() => AppLog.instance = before);
    final told = <Object>[];
    AppLog.listener = (source, error, _) {
      if (source == 'page-requests') told.add(error);
    };
    addTearDown(() => AppLog.listener = null);
    final old = File('${root.path}/$pageRequestsDir/1.done');
    await old.create(recursive: true);
    await old.setLastModified(DateTime.now().subtract(const Duration(days: 3)));
    final request = await ask(
      const PageRequest.rename(id: 'id-a', path: 'notes/a.typ', title: 'Beta'),
    );
    final other = await ask(
      const PageRequest.rename(id: 'id-x', path: 'notes/a.typ', title: 'New'),
    );
    final broken = File('${root.path}/$pageRequestsDir/2.json');
    await broken.writeAsString('{"path": "notes/a.typ", Beta');
    await open();
    expect(
      (await answer(request)).message,
      allOf(contains('notes/a.typ to "Beta"'), contains('already exists')),
    );
    expect((await answer(other)).message, contains('notes/a.typ has another'));
    await answer(broken);
    final requests = logged.where((line) => line.startsWith('page-requests'));
    expect(
      requests,
      containsAll([
        allOf(contains('rename a page'), contains('already exists')),
        contains('rename a page: The page at … has another id'),
        contains('read a page request: FormatException'),
      ]),
    );
    // One report for each, and of an error its own kind.
    expect(told, hasLength(3));
    expect(told.whereType<FormatException>(), hasLength(1));
    // The person may send the log to somebody.
    for (final name in ['notes/', 'Beta', 'New', 'id-']) {
      expect(requests, everyElement(isNot(contains(name))));
    }
    expect(await old.exists(), isTrue);
  });

  test('a request waits when its vault is left before it is done', () async {
    final index = await scanVaultStorage(storage);
    var current = true;
    final did = <String>[];
    PageRequests requests() => PageRequests(root, (
      current: () => current,
      refresh: () async => current = false,
      index: () => index,
      readOnly: () async => false,
      rename: (path, title) async {
        did.add('$path $title');
        return (ok: true, message: 'Renamed', path: path);
      },
      join: (_, _) async {},
    ));
    final request = await ask(rename);
    final leaving = requests();
    await leaving.run();
    leaving.close();
    expect(did, isEmpty);
    final claim = File(request.path.replaceFirst('.json', '.running'));
    expect(await claim.exists(), isTrue);
    expect(
      await File(request.path.replaceFirst('.json', '.done')).exists(),
      isFalse,
    );
    // The next opening of the vault takes it up.
    await open();
    expect((await answer(request)).path, 'notes/Delta.typ');
  });

  test('a claim of a stopped app is carried out again', () async {
    await page('notes/a.typ', 'id-a', 'Delta', 'Alpha body.\n');
    final request = await ask(rename);
    await request.rename(request.path.replaceFirst('.json', '.running'));
    await open();
    final said = await answer(request);
    expect(said.ok, isTrue, reason: said.message);
    expect(said.path, 'notes/a.typ');
  });

  test('a request that is taken back does nothing', () async {
    final request = await ask(rename);
    await request.delete();
    final other = await ask(join);
    await open();
    await answer(other);
    expect(await storage.exists('notes/a.typ'), isTrue);
    expect(await storage.exists('notes/Delta.typ'), isFalse);
  });

  test('a join that was done before the app stopped is answered', () async {
    final request = await ask(join);
    await open();
    expect((await answer(request)).ok, isTrue);
    // The next app finds the claim, but no answer.
    workspace.dispose();
    await File(request.path.replaceFirst('.json', '.done')).delete();
    await File(
      request.path.replaceFirst('.json', '.running'),
    ).writeAsString(jsonEncode(join.toJson()));
    final kept = await storage.readText('notes/a.typ');
    workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _LinkInspector(),
      reconcileTasks: (_) async {},
    );
    await open();
    final said = await answer(request);
    expect(said.ok, isTrue, reason: said.message);
    expect(said.path, 'notes/a.typ');
    expect(await storage.readText('notes/a.typ'), kept);
  });

  // Stopped in between, the next start would say that the page is not there.
  test(
    'the old names lead to the kept page before the other one goes',
    () async {
      final watched = storage = _Watched(root);
      Map<String, String>? then;
      watched.beforeDelete = (path) async {
        if (path == 'notes/b.typ') then = await loadRedirects(storage);
      };
      final request = await ask(join);
      await open();
      expect((await answer(request)).ok, isTrue);
      expect(then?['id-b'], 'id-a');
    },
  );

  test('watching that broke starts again', () async {
    final before = PageRequests.firstPause;
    PageRequests.firstPause = const Duration(milliseconds: 1);
    addTearDown(() => PageRequests.firstPause = before);
    final watches = <StreamController<FileSystemEvent>>[];
    final requests = PageRequests(
      root,
      (
        current: () => true,
        refresh: () async {},
        index: () => null,
        readOnly: () async => true,
        rename: (_, _) => throw UnimplementedError(),
        join: (_, _) => throw UnimplementedError(),
      ),
      watchFolder: (_) {
        watches.add(StreamController());
        return watches.last.stream;
      },
    );
    addTearDown(requests.close);
    requests.start(watch: true);
    await requests.run();
    // One arrives that nothing tells about.
    final request = await ask(rename);
    watches.single.addError(const FileSystemException('too many files'));
    expect((await answer(request)).message, contains('only read'));
    expect(watches, hasLength(2));
    requests.close();
  });

  test('the pause before watching again is short once it worked', () async {
    final before = PageRequests.firstPause;
    PageRequests.firstPause = const Duration(milliseconds: 50);
    addTearDown(() => PageRequests.firstPause = before);
    final watches = <StreamController<FileSystemEvent>>[];
    final requests = PageRequests(
      root,
      (
        current: () => false,
        refresh: () async {},
        index: () => null,
        readOnly: () async => true,
        rename: (_, _) => throw UnimplementedError(),
        join: (_, _) => throw UnimplementedError(),
      ),
      watchFolder: (_) {
        watches.add(StreamController());
        return watches.last.stream;
      },
    );
    addTearDown(requests.close);
    requests.start(watch: true);
    // 50, 100, 200 and 400 ms: the next would be 800.
    for (var i = 1; i <= 4; i++) {
      watches.last.addError(const FileSystemException('too many files'));
      await until(() => watches.length > i);
    }
    watches.last.add(FileSystemCreateEvent('${root.path}/a.tmp', false));
    final since = Stopwatch()..start();
    watches.last.addError(const FileSystemException('too many files'));
    await until(() => watches.length > 5);
    expect(since.elapsedMilliseconds, lessThan(600));
  });
}
