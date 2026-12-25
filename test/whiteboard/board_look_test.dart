import 'dart:async';
import 'dart:io';

import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

/// Looking at a board writes nothing to the vault, the view stays on this
/// device, and a save that failed is tried again.
void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('board-look'));
  tearDown(() => deleteTempDir(dir));

  const board = Board(
    id: 'plan',
    title: 'Plan',
    layout: 'free',
    cards: [BoardCard(id: 'c', type: 'text', text: 'Step', x: 20, y: 20)],
  );
  File file() => File('${dir.path}/${boardPath('plan')}');

  Future<dynamic> open(
    WidgetTester tester,
    VaultStorage storage, {
    Map<String, String> prefs = const {},
    ValueChanged<Map<String, String>>? onPrefs,
    void Function(Future<void> Function())? registerFlush,
  }) async {
    final hash = await tester.runAsync(() async {
      if (!file().existsSync()) {
        await writeBoard(LocalVaultStorage(dir), board);
      }
      return storage.hash(boardPath('plan'));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          key: UniqueKey(),
          board: board,
          storage: storage,
          index: null,
          initialHash: hash,
          prefs: prefs,
          onPrefs: onPrefs,
          registerFlush: registerFlush,
        ),
      ),
    );
    await tester.pump();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  Future<void> finish(WidgetTester tester, Future<void> work) async {
    var done = false;
    unawaited(work.whenComplete(() => done = true).catchError((Object _) {}));
    await settleUntil(tester, () => done);
    expect(done, isTrue);
  }

  testWidgets('a pan leaves the file alone and is kept on this device', (
    tester,
  ) async {
    final kept = <String, String>{};
    final storage = LocalVaultStorage(dir);
    final state = await open(tester, storage, onPrefs: kept.addAll);
    final before = file().readAsStringSync();
    state.transform.value = Matrix4.identity()
      ..translateByDouble(-24900, -24950, 0, 1)
      ..scaleByDouble(0.5, 0.5, 0.5, 1);
    await tester.pump(const Duration(seconds: 3));
    await finish(tester, state.writes as Future<void>);
    expect(file().readAsStringSync(), before);
    expect(kept, {'whiteboard.plan.look': '100.0 50.0 0.5'});

    final again = await open(tester, storage, prefs: kept);
    expect(again.transform.value.getMaxScaleOnAxis(), 0.5);
    expect(again.transform.value.storage[12], -24900);
  });

  testWidgets('a view is kept when the board closes at once', (tester) async {
    final kept = <String, String>{};
    final state = await open(
      tester,
      LocalVaultStorage(dir),
      onPrefs: kept.addAll,
    );
    state.transform.value = Matrix4.identity()
      ..translateByDouble(-49990, -49980, 0, 1);
    await tester.pumpWidget(const SizedBox());
    expect(kept, {'whiteboard.plan.look': '10.0 20.0 1.0'});
  });

  testWidgets('a save that failed is tried again on leaving the view', (
    tester,
  ) async {
    final storage = _FailingStorage(dir);
    late Future<void> Function() flush;
    final state = await open(
      tester,
      storage,
      registerFlush: (callback) => flush = callback,
    );
    storage.failing = true;
    state.addCard('text', text: 'New words');
    await tester.pump(const Duration(milliseconds: 600));
    await settleUntil(tester, () => state.saveFailed as bool);
    expect(state.saveFailed, isTrue);
    storage.failing = false;
    await finish(tester, flush());
    expect(state.saveFailed, isFalse);
    expect(file().readAsStringSync(), contains('New words'));
  });

  test('a damaged setting gives no view', () {
    for (final text in [null, '', '1 2', 'a b c']) {
      expect(boardViewFrom(text), isNull);
    }
  });
}

class _FailingStorage extends LocalVaultStorage {
  _FailingStorage(super.root);
  bool failing = false;

  @override
  Future<void> writeText(String path, String content) => failing
      ? throw const FileSystemException('no room')
      : super.writeText(path, content);
}
