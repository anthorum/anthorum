// frame: w64_note_mermaid_fence
// frame: w64_note_mermaid_converted
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/rich_editor/mermaid_link.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mermaid-convert');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  Future<({AnthorumEditingController controller, List<String> saved})> pump(
    WidgetTester tester,
    String source,
  ) async {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            boardStorage: storage,
          ),
        ),
      ),
    );
    final at = controller.text.indexOf('graph');
    if (at >= 0) {
      controller.selection = TextSelection.collapsed(offset: at + 2);
    } else {
      // W67.C-14: a lone fence is a code block; tapping it puts the caret on it.
      await tester.tap(find.byKey(const Key('code-block-scroll')));
    }
    await tester.pumpAndSettle();
    return (controller: controller, saved: saved);
  }

  Future<List<Board>> boards(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final d = Directory('${dir.path}/boards');
        if (!d.existsSync()) return <Board>[];
        return [
          for (final f in d.listSync().whereType<File>())
            parseBoard(f.readAsStringSync()),
        ];
      }))!;

  Future<void> convert(WidgetTester tester, bool Function() done) async {
    await tester.tap(find.text('Convert to whiteboard'));
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
  }

  const fence = '```mermaid\ngraph TD\nA[Ada] --> B[Byron]\n```\n';
  const source = '= Family notes\n\n$fence\nNext.\n';

  testWidgets(
    'Convert to whiteboard saves a board and links it under the fence',
    (tester) async {
      final e = await pump(tester, source);
      await convert(tester, () => e.saved.isNotEmpty);
      final saved = await boards(tester);
      expect(saved, hasLength(1));
      expect(saved.single.cards, hasLength(2));
      expect(e.saved, hasLength(1));
      // Every other byte stays: the link line is the only addition.
      expect(
        e.saved.single,
        source.replaceFirst(
          '```\n\nNext',
          '```\n#link("board:${saved.single.id}")[Board: ${saved.single.title}]\n\nNext',
        ),
      );
      expect(e.saved.single, contains(fence));
    },
  );

  testWidgets('the board link line survives an edit elsewhere byte-identical', (
    tester,
  ) async {
    final linked = source.replaceFirst(
      '```\n\nNext',
      '```\n#link("board:mermaid-1")[Board: Flow]\n\nNext',
    );
    final e = await pump(tester, linked);
    expect(e.controller.document.toSource(), linked);
    e.controller.loadSource(linked.replaceFirst('Next.', 'Next one.'));
    expect(
      e.controller.document.toSource(),
      linked.replaceFirst('Next.', 'Next one.'),
    );
  });

  testWidgets('a fence the parser refuses names its line and writes nothing', (
    tester,
  ) async {
    const bad = '= Notes\n\n```mermaid\ngraph TD\nA --> B\nend\n```\n\nNext.\n';
    final e = await pump(tester, bad);
    await convert(
      tester,
      () => find.textContaining('Mermaid line').evaluate().isNotEmpty,
    );
    expect(
      find.text('Not drawn: Mermaid line 3 is not clear: end'),
      findsOneWidget,
    );
    expect(await boards(tester), isEmpty);
    expect(e.saved, isEmpty);
    expect(e.controller.document.toSource(), bad);
  });

  // W64.38j (P30): Logseq imports put the fence inside a list item; 2024-03-19 in the real vault.
  testWidgets('a fence inside a list item offers Convert to whiteboard', (
    tester,
  ) async {
    const listed =
        '- \\#mermaid\n  - ```mermaid\n    graph LR\n    A --> B\n    ```\n- after\n';
    final e = await pump(tester, listed);
    expect(find.text('Convert to whiteboard'), findsOneWidget);
    await convert(tester, () => e.saved.isNotEmpty);
    expect((await boards(tester)).single.cards, hasLength(2));
    expect(
      e.saved.single,
      startsWith(listed.substring(0, listed.indexOf('- after'))),
    );
  });

  testWidgets('what is typed while the board is written stays', (tester) async {
    final e = await pump(tester, source);
    final slow = _SlowBoards(dir);
    storage = slow;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: e.controller,
            onInsert: () async {},
            boardStorage: slow,
          ),
        ),
      ),
    );
    await tester.pump();
    await convert(tester, () => slow.writing);
    // Another diagram above it, and words below.
    final typed = source
        .replaceFirst(fence, '```mermaid\ngraph TD\nX --> Y\n```\n\n$fence')
        .replaceFirst('Next.', 'Next words.');
    e.controller.replaceSource(typed);
    e.saved.clear();
    slow.go.complete();
    for (var i = 0; i < 100 && e.saved.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    expect(e.saved.single, contains('Next words.'));
    expect(e.saved.single, contains('$fence#link("board:mermaid-1")'));
    expect('#link('.allMatches(e.saved.single), hasLength(1));
  });

  test('two diagrams converted at once are two boards', () async {
    Board make(String id) =>
        mermaidTextBoard('graph TD\nA-->B', id: id, title: id);
    final ids = await Future.wait([
      writeMermaidBoard(storage, make),
      writeMermaidBoard(storage, make),
    ]);
    expect(ids.toSet(), {'mermaid-1', 'mermaid-2'});
  });
}

/// Holds the write of a board until [go].
class _SlowBoards extends LocalVaultStorage {
  _SlowBoards(super.root);
  final go = Completer<void>();
  bool writing = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path.startsWith('boards/')) {
      writing = true;
      await go.future;
    }
    return super.writeBytes(path, bytes);
  }
}
