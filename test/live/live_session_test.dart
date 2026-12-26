import 'dart:async';
import 'dart:io';

import 'package:anthorum/live/live_link.dart';
import 'package:anthorum/live/live_session.dart';
import 'package:anthorum/live/live_text.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

class _Inspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    final note = scanNote(input.path, input.source);
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': note.id,
          'title': note.title,
          'kind': note.kind,
        },
      ),
    ];
  }
}

/// A link joined to others in memory. Messages go through their bytes.
class _MemoryLink extends LiveLink {
  _MemoryLink(this.id) : super(selfId: () => id);

  final String id;
  final _others = <String, _MemoryLink>{};
  final _incoming = StreamController<(String, LiveMessage)>.broadcast();
  final _changes = StreamController<Set<String>>.broadcast();

  @override
  Stream<(String, LiveMessage)> get messages => _incoming.stream;
  @override
  Set<String> get connected => {..._others.keys};
  @override
  Stream<Set<String>> get connectedChanges => _changes.stream;

  void join(_MemoryLink other) {
    for (final (one, two) in [(this, other), (other, this)]) {
      if (one._others.containsKey(two.id)) continue;
      one._others[two.id] = two;
      one._changes.add(one.connected);
    }
  }

  @override
  void disconnect() {
    for (final other in _others.values.toList()) {
      other._others.remove(id);
      other._changes.add(other.connected);
    }
    _others.clear();
    _changes.add(connected);
  }

  @override
  void send(LiveMessage message, {String? to}) {
    for (final other in _others.values.toList()) {
      if (to == null || to == other.id) {
        other._incoming.add((id, LiveMessage.fromBytes(message.toBytes())));
      }
    }
  }
}

const _path = 'notes/plan.typ';

String _note(String body) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "plan", title: "Plan", kind: "note")\n\n$body\n';

class _Device {
  _Device(this.id, this.root);

  final String id;
  final Directory root;
  late final link = _MemoryLink(id);
  late final storage = LocalVaultStorage(root);
  final changes = <LiveTextChange>[];
  int syncs = 0;
  late final workspace = WorkspaceController(
    taskScheduler: TaskScheduler(),
    inspector: _Inspector(),
    reconcileTasks: (_) async {},
    unsavedFolder: Directory('${root.path}-unsaved'),
  )..onLiveChange = changes.add;

  Future<void> open(String body) async {
    await workspace.openVault(
      VaultEntry(id: id, name: id, path: root.path),
      storage: storage,
    );
    await storage.createDirectory('notes');
    await workspace.vault!.saveNote(_path, _note(body));
    await show(_path);
  }

  Future<void> show(String path) async {
    final snapshot = await workspace.readNoteSnapshot(path);
    expect(workspace.adoptNoteRead(path, snapshot), isTrue);
  }

  void start(List<_Device> others) => workspace.livePeers = LivePeers(
    vault: workspace.vault!,
    link: link,
    connect: () async {
      for (final other in others) {
        link.join(other.link);
      }
    },
    disconnect: link.disconnect,
    sync: () async => syncs++,
  );

  void type(String before, String word) {
    final at = workspace.source.indexOf(before);
    expect(at, isNonNegative);
    workspace.edit(workspace.source.replaceRange(at, at, word));
  }

  Set<String> get peers => workspace.live?.peers ?? const {};
  Future<String> get file => storage.readText(_path);
}

Future<void> _until(bool Function() done, [String what = 'condition']) async {
  for (var i = 0; !done(); i++) {
    if (i == 800) fail('Not in time: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late _Device a;
  late _Device b;

  Future<_Device> device(String id, String body) async {
    final made = _Device(id, await Directory('${temp.path}/$id').create());
    await made.open(body);
    addTearDown(() async {
      await made.workspace.shutdown();
      made.workspace.dispose();
    });
    return made;
  }

  Future<void> live(String bodyA, [String? bodyB]) async {
    a = await device('aaa', bodyA);
    b = await device('bbb', bodyB ?? bodyA);
    a.start([b]);
    b.start([a]);
  }

  Future<void> together() => _until(
    () => a.peers.contains('bbb') && b.peers.contains('aaa'),
    'both live',
  );

  setUp(() async {
    final before = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = before);
    temp = await Directory.systemTemp.createTemp('live-session-');
    addTearDown(() => deleteTempDir(temp));
  });

  test('typing on one device shows on the other, both ways', () async {
    await live('Milk and bread');
    await together();
    a.type('Milk', 'Fresh ');
    await _until(() => b.workspace.source == _note('Fresh Milk and bread'));
    b.type('bread', 'warm ');
    await _until(
      () => a.workspace.source == _note('Fresh Milk and warm bread'),
    );
    expect(b.workspace.source, a.workspace.source);
  });

  test('both type in one line at once: both words stay', () async {
    await live('Milk and bread');
    await together();
    a.type('bread', 'white ');
    b.type('bread', 'dark ');
    a.type('Milk', 'Cold ');
    await _settle();
    expect(a.workspace.source, b.workspace.source);
    for (final word in ['white ', 'dark ', 'Cold Milk and ']) {
      expect(a.workspace.source, contains(word));
    }
  });

  test('what was typed before the answer came is sent too', () async {
    await live('Milk and bread');
    // Both have sent their offer and got nothing yet.
    a.type('Milk', 'Cold ');
    b.type('bread', 'dark ');
    await together();
    await _settle();
    expect(a.workspace.source, b.workspace.source);
  });

  test('the caret of the receiving side stays on its character', () async {
    await live('Milk and bread');
    await together();
    final before = b.workspace.source.indexOf('bread');
    a.type('Milk', 'Fresh ');
    await _until(() => b.changes.isNotEmpty);
    expect(b.changes.single.moved(before), b.workspace.source.indexOf('bread'));
    b.changes.clear();
    final milk = b.workspace.source.indexOf('Milk');
    a.type('bread', 'rye ');
    await _until(() => b.changes.isNotEmpty);
    expect(b.changes.single.moved(milk), milk);
  });

  test('text the editor still holds back is not lost', () async {
    await live('Milk and bread');
    await together();
    var held = true;
    b.workspace.flushEditor = () {
      if (!held) return;
      held = false;
      b.type('bread', 'dark ');
    };
    a.type('Milk', 'Cold ');
    await _until(() => a.workspace.source == _note('Cold Milk and dark bread'));
    expect(b.workspace.source, a.workspace.source);
  });

  test('different texts do not start, and ask for a sync', () async {
    await live('Milk and bread', 'Milk and butter');
    await _until(() => a.syncs > 0 && b.syncs > 0);
    a.type('Milk', 'Cold ');
    await _settle();
    expect(a.peers, isEmpty);
    expect(b.peers, isEmpty);
    expect(b.workspace.source, _note('Milk and butter'));
  });

  test('it says once when it stops because the texts stay different', () async {
    final one = _MemoryLink('one');
    final two = _MemoryLink('two');
    one.join(two);
    final stopped = <String>[];
    final sessions = [
      for (final (link, text) in [(one, 'Milk'), (two, 'Bread')])
        LiveSession(
          note: _path,
          text: _note(text),
          link: link,
          onChange: (_) {},
          flush: () {},
          refresh: () async {},
          sync: () async {},
          onStopped: () => stopped.add(link.id),
          retry: const Duration(milliseconds: 1),
        ),
    ];
    addTearDown(() {
      for (final session in sessions) {
        session.close();
      }
    });
    await _until(() => stopped.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(stopped.toSet().length, stopped.length);
  });

  test('it starts once the sync has brought the same text', () async {
    await live('Milk and bread', 'Milk and butter');
    await _until(() => b.syncs > 0);
    // As a sync from the other device leaves it: only the file changed.
    await b.storage.writeText(_path, _note('Milk and bread'));
    await together();
    expect(b.workspace.source, a.workspace.source);
  });

  test('a text another program wrote goes to the other device', () async {
    await live('Milk and bread');
    await together();
    await a.storage.writeText(_path, _note('Milk and bread, eggs'));
    await a.workspace.applyExternalChanges({_path});
    await _until(() => b.workspace.source == _note('Milk and bread, eggs'));
  });

  test('an older text of this session in the file changes nothing', () async {
    await live('Milk and bread');
    await together();
    a.type('Milk', 'Cold ');
    a.type('bread', 'dark ');
    await _until(() => !a.workspace.dirty && !b.workspace.dirty);
    final now = a.workspace.source;
    await b.storage.writeText(_path, _note('Cold Milk and bread'));
    await b.workspace.applyExternalChanges({_path});
    await _settle();
    expect(b.workspace.source, now);
    expect(a.workspace.source, now);
  });

  test('closing the note ends it, opening it again starts it', () async {
    await live('Milk and bread');
    await together();
    a.type('Milk', 'Cold ');
    await _until(() => !a.workspace.dirty && !b.workspace.dirty);
    await a.workspace.vault!.saveNote('notes/other.typ', _note('Other'));
    await a.show('notes/other.typ');
    await _until(() => b.peers.isEmpty);
    b.type('bread', 'dark ');
    await _settle();
    expect(a.workspace.source, _note('Other'));

    // The file as an ordinary sync brings it.
    await a.storage.writeText(_path, b.workspace.source);
    await a.show(_path);
    await together();
    a.type('Milk', 'Very ');
    await _until(() => b.workspace.source == a.workspace.source);
    expect(b.workspace.source, _note('Cold Very Milk and dark bread'));

    a.workspace.livePeers = null; // the app goes to the background
    await _until(() => b.peers.isEmpty);
    expect(a.workspace.live, isNull);
    expect(a.link.connected, isEmpty);
  });

  test('a third device gets what was typed before it came', () async {
    await live('Milk and bread');
    await together();
    final c = await device('ccc', 'Milk and bread');
    a.type('Milk', 'Cold ');
    // Paired with the first device only.
    c.start([a]);
    await _until(() => c.peers.contains('aaa'));
    b.type('bread', 'dark ');
    await _until(() => c.workspace.source == _note('Cold Milk and dark bread'));
    c.type('Milk', 'Oat ');
    await _until(
      () => b.workspace.source == _note('Cold Oat Milk and dark bread'),
    );
  });

  test('both files end the same and a sync finds no conflict', () async {
    await live('Milk and bread');
    final server = VaultDavServer(storage: a.storage, password: 'secret');
    final port = await server.start();
    addTearDown(server.close);
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: 'aaa',
    );
    Future<bool> sync() =>
        b.workspace.syncNow(trigger: 'peer', configOverride: config);
    expect(await sync(), isTrue);
    await together();

    a.type('Milk', 'Cold ');
    b.type('bread', 'dark ');
    // Asked for while both type: it waits until both have saved.
    final during = sync();
    await _settle();
    a.type('bread', 'very ');
    expect(await during, isTrue);
    expect(await a.file, a.workspace.source);
    expect(await b.file, await a.file);
    expect(await loadSyncConflicts(b.workspace.vault!), isEmpty);

    b.type('Milk', 'Oat ');
    await _until(() => a.workspace.source == b.workspace.source);
    await _until(() => !a.workspace.dirty && !b.workspace.dirty);
    a.workspace.livePeers = null;
    b.workspace.livePeers = null;
    expect(await sync(), isTrue);
    expect(await b.file, await a.file);
    expect(await b.file, contains('Oat Milk'));
    expect(await loadSyncConflicts(b.workspace.vault!), isEmpty);
    expect(await loadSyncConflicts(a.workspace.vault!), isEmpty);
  });

  group('the rich editor', () {
    AnthorumEditingController editor(String source, List<String> out) {
      final made = AnthorumEditingController(
        source: source,
        onSourceChanged: out.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(made.dispose);
      return made;
    }

    test('keeps the caret and the word being composed', () {
      final out = <String>[];
      final rich = editor('Milk and bread', out);
      rich.value = const TextEditingValue(
        text: 'Milk and dabread',
        selection: TextSelection.collapsed(offset: 11),
        composing: TextRange(start: 9, end: 11),
      );
      expect(out, isEmpty);
      rich.handOverComposition();
      expect(out, ['Milk and dabread']);
      rich.takeSource('Cold Milk and dabread');
      expect(rich.text, 'Cold Milk and dabread');
      expect(rich.selection, const TextSelection.collapsed(offset: 16));
      expect(rich.value.composing, const TextRange(start: 14, end: 16));
      // The keyboard goes on with the word and ends it.
      rich.value = const TextEditingValue(
        text: 'Cold Milk and dark bread',
        selection: TextSelection.collapsed(offset: 19),
      );
      expect(out.last, 'Cold Milk and dark bread');
    });

    test('keeps an empty line that was just opened', () {
      final out = <String>[];
      final rich = editor('one\n\ntwo', out);
      rich.selection = const TextSelection.collapsed(offset: 3);
      rich.value = const TextEditingValue(
        text: 'one\n\n\ntwo',
        selection: TextSelection.collapsed(offset: 4),
      );
      final text = rich.text;
      final caret = rich.selection.extentOffset;
      rich.takeSource(out.last.replaceFirst('two', 'two more'));
      expect(rich.text, '$text more');
      expect(rich.selection.extentOffset, caret);
    });
  });

  testWidgets('the long page editor keeps focus and caret', (tester) async {
    final lines = List.generate(40, (i) => 'line $i');
    final out = <String>[];
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirtualPlainEditor(
            key: key,
            source: lines.join('\n'),
            onChanged: out.add,
          ),
        ),
      ),
    );
    final field = find.widgetWithText(TextField, 'line 3');
    await tester.showKeyboard(field);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'line 3 mine',
        selection: TextSelection.collapsed(offset: 11),
      ),
    );
    key.currentState!.flush();
    expect(out.last.split('\n')[3], 'line 3 mine');

    // A line above, and a word in the line being typed in.
    key.currentState!.takeSource(['above', ...out.last.split('\n')].join('\n'));
    await tester.pump();
    key.currentState!.takeSource(
      [
        'above',
        ...out.last.split('\n'),
      ].join('\n').replaceFirst('line 3 mine', 'the line 3 mine'),
    );
    await tester.pump();
    final focused = tester.widget<EditableText>(
      find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.focusNode.hasFocus,
      ),
    );
    expect(focused.controller.text, 'the line 3 mine');
    expect(focused.controller.selection.extentOffset, 15);
    expect(tester.testTextInput.isVisible, isTrue);
  });
}
