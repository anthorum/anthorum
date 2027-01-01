import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/conflict_merge.dart';
import 'package:anthorum/nextcloud_sync/page_check.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';

import '../support/temp_dir.dart';
import '../support/typst_compile.dart';

/// Lines without their endings; no empty line after the last ending.
List<String> _lines(String text) {
  if (text.isEmpty) return const [];
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  return lines.last.isEmpty ? lines.sublist(0, lines.length - 1) : lines;
}

Set<int> _of(List<ConflictBlock> blocks, ConflictSide side) => {
  for (var i = 0; i < blocks.length; i++)
    if (blocks[i].side == side) i,
};

/// Whether [part] is in [whole] in the same order. That also means every line
/// is there at least as many times as in [part].
bool _inOrder(List<String> part, List<String> whole) {
  var at = 0;
  for (final line in whole) {
    if (at < part.length && part[at] == line) at++;
  }
  return at == part.length;
}

void _checkRules(String local, String remote) {
  final reason = 'local=${local.codeUnits} remote=${remote.codeUnits}';
  final blocks = conflictBlocks(local, remote);
  final both = _lines(mergeConflictBlocks(blocks));
  expect(_inOrder(_lines(local), both), isTrue, reason: reason);
  expect(_inOrder(_lines(remote), both), isTrue, reason: reason);
  expect(
    mergeConflictBlocks(blocks, unticked: _of(blocks, ConflictSide.remote)),
    local,
    reason: reason,
  );
  expect(
    mergeConflictBlocks(blocks, unticked: _of(blocks, ConflictSide.local)),
    remote,
    reason: reason,
  );
}

const _local = '= Harbor\n- one\n- tea with Ines\n- last\n';
const _remote = '= Harbor\n- one\n- lunch with Mara\n- last\n- new here\n';

const _import = '#import "/_system/tylog.typ" as tylog\n';

/// A page whose header has [arguments], one per line.
String _page(List<String> arguments, [String body = '= Harbor\n']) =>
    '$_import\n#show: tylog.note.with(\n'
    '${arguments.map((line) => '  $line\n').join()})\n\n$body';

String _keepBoth(String local, String remote, {String from = 'Nextcloud'}) =>
    mergeConflictBlocks(conflictBlocks(local, remote), remoteName: from);

/// The argument names directly inside the call [source], in order.
List<String> _argumentNames(String source) {
  final code = source.substring(source.indexOf('('));
  final names = <String>[];
  var depth = 0;
  final token = RegExp(
    r'//[^\n]*|"(?:\\.|[^"\\])*"|[(\[]|[)\]]|([a-z_]+)\s*:|[^]',
  );
  for (final match in token.allMatches(code)) {
    final text = match[0]!;
    if (text == '(' || text == '[') depth++;
    if (text == ')' || text == ']') depth--;
    if (match[1] != null && depth == 1) names.add(match[1]!);
  }
  return names;
}

String _header(String page) =>
    page.substring(page.indexOf('#show'), noteHeaderEnd(page));

/// A vault with the app's own page helper.
Future<LocalVaultStorage> _vault() async {
  final dir = await Directory.systemTemp.createTemp('conflict_merge_');
  addTearDown(() => deleteTempDir(dir));
  await Directory('${dir.path}/_system').create();
  await File('typst/tylog/lib.typ').copy('${dir.path}/_system/tylog.typ');
  return LocalVaultStorage(dir);
}

void main() {
  group('conflictBlocks', () {
    test('a line changed on both sides stays twice, this device first', () {
      final blocks = conflictBlocks(_local, _remote);
      expect(
        [for (final b in blocks) (b.side, b.text)],
        [
          (ConflictSide.both, '= Harbor\n- one\n'),
          (ConflictSide.local, '- tea with Ines\n'),
          (ConflictSide.remote, '- lunch with Mara\n'),
          (ConflictSide.both, '- last\n'),
          (ConflictSide.remote, '- new here\n'),
        ],
      );
      expect(
        mergeConflictBlocks(blocks),
        '= Harbor\n- one\n- tea with Ines\n- lunch with Mara\n- last\n'
        '- new here\n',
      );
    });

    test('unticking one block drops only its lines', () {
      final blocks = conflictBlocks(_local, _remote);
      expect(
        mergeConflictBlocks(blocks, unticked: {4}),
        '= Harbor\n- one\n- tea with Ines\n- lunch with Mara\n- last\n',
      );
      expect(
        mergeConflictBlocks(blocks, unticked: {1, 2, 4}),
        '= Harbor\n- one\n- last\n',
      );
    });

    test('a missing last newline never glues two lines together', () {
      expect(mergeConflictBlocks(conflictBlocks('a\nb', 'a\nc')), 'a\nb\nc');
      // The last line is the same line, not a changed one.
      expect(conflictBlocks('a\nb', 'a\nb\nc\n').map((b) => b.side), [
        ConflictSide.both,
        ConflictSide.remote,
      ]);
      _checkRules('a\nb', 'a\nb\nc\n');
      _checkRules('x\nb', 'b\n');
    });

    test('a long page shows its changed lines, not itself twice', () {
      // D.101, 2026-12-26: 2,503 lines, one changed on both devices and one on
      // the other device; "Keep both" gave a page of 4,854 lines.
      List<String> page() => [for (var i = 0; i < 2503; i++) '- line $i\n'];
      final local = (page()..[50] = '- here\n').join();
      final remote =
          (page()
                ..[50] = '- there\n'
                ..[2400] = '- there too\n')
              .join();
      final blocks = conflictBlocks(local, remote);
      expect(
        [
          for (final b in blocks)
            if (b.side != ConflictSide.both) (b.side, b.text),
        ],
        [
          (ConflictSide.local, '- here\n'),
          (ConflictSide.remote, '- there\n'),
          (ConflictSide.local, '- line 2400\n'),
          (ConflictSide.remote, '- there too\n'),
        ],
      );
      expect(_lines(mergeConflictBlocks(blocks)), hasLength(2505));
      _checkRules(local, remote);

      final random = Random(11);
      List<String> edited() {
        final lines = page();
        for (var i = lines.length - 1; i >= 0; i -= 1 + random.nextInt(40)) {
          switch (random.nextInt(3)) {
            case 0:
              lines.removeAt(i);
            case 1:
              lines.insert(i, '- line ${random.nextInt(2503)}\n');
            default:
              lines[i] = '- new ${random.nextInt(9)}\n';
          }
        }
        return lines;
      }

      for (var round = 0; round < 10; round++) {
        _checkRules(edited().join(), edited().join());
      }
    });

    test('two long pages with little in common give one block per side', () {
      String page(String name) =>
          [for (var i = 0; i < 2500; i++) '$name $i\n'].join();
      final blocks = conflictBlocks(page('here'), page('there'));
      expect(blocks.map((b) => b.side), [
        ConflictSide.local,
        ConflictSide.remote,
      ]);
      _checkRules(page('here'), page('there'));
    });

    test('copies that differ only in line endings stay choosable', () {
      const crlf = 'a\r\nb\r\n', lf = 'a\nb\n';
      _checkRules(crlf, lf);
      _checkRules('a\nb', lf);
      // Kept once, not every line twice.
      expect(_lines(mergeConflictBlocks(conflictBlocks(crlf, lf))), ['a', 'b']);
    });

    test('equal and empty copies', () {
      expect(conflictBlocks('', ''), isEmpty);
      expect(conflictBlocks('a\n', 'a\n').single.side, ConflictSide.both);
      _checkRules('', 'a\n');
      _checkRules('a', '');
      _checkRules('\n', '');
    });

    test('a huge change becomes one block per side', () {
      String lines(String word) =>
          [for (var i = 0; i < 2100; i++) '$word $i\n'].join();
      final local = 'top\n${lines('here')}end\n';
      final remote = 'top\n${lines('there')}end\n';
      expect(conflictBlocks(local, remote).map((b) => b.side), [
        ConflictSide.both,
        ConflictSide.local,
        ConflictSide.remote,
        ConflictSide.both,
      ]);
      _checkRules(local, remote);
    });

    test('random pairs: both kept, only local, only remote', () {
      final random = Random(20261223);
      String copy() {
        final out = StringBuffer();
        final count = random.nextInt(12);
        for (var i = 0; i < count; i++) {
          out.write(const ['', 'a', 'b', 'c', '- d', ' '][random.nextInt(6)]);
          if (i < count - 1 || random.nextBool()) {
            out.write(random.nextInt(5) == 0 ? '\r\n' : '\n');
          }
        }
        return out.toString();
      }

      for (var i = 0; i < 3000; i++) {
        _checkRules(copy(), copy());
      }
    });
  });

  group('one page of two', () {
    test('two titles: the other one is a comment below', () {
      expect(
        _keepBoth(
          _page(['id: "harbor",', 'title: "Harbor",', 'date: none,']),
          _page(['id: "harbor",', 'title: "Old harbor",', 'date: none,']),
        ),
        _page([
          'id: "harbor",',
          'title: "Harbor",',
          '// title: "Old harbor" (from Nextcloud)',
          'date: none,',
        ]),
      );
    });

    test('the comment has the name the screen uses', () {
      expect(
        _keepBoth(
          _page(['title: "A"']),
          _page(['title: "B"']),
          from: "Mara's\nPixel 8",
        ),
        _page(['title: "A",', '// title: "B" (from Mara\'s Pixel 8)']),
      );
    });

    test('two lists of tags become their union', () {
      String tags(String local, String remote) {
        final merged = _keepBoth(
          _page(['tags: $local,']),
          _page(['tags: $remote,']),
        );
        expect(merged, isNot(contains('//')));
        return RegExp(r'tags: ([^]*?),\n\)').firstMatch(merged)![1]!;
      }

      expect(
        tags('("sea", "work",)', '("work", "boat", "sea", "tea",)'),
        '("sea", "work", "boat", "tea",)',
      );
      expect(tags('("sea", "work")', '("tea",)'), '("sea", "work", "tea",)');
      expect(tags('()', '("tea",)'), '("tea",)');
      expect(tags('("sea",)', '()'), '("sea",)');
      expect(tags('("sea")', '("tea")'), '("sea", "tea",)');
      expect(
        tags('(\n    "sea",\n    "work"\n  )', '("tea",)'),
        '(\n    "sea",\n    "work",\n    "tea",\n  )',
      );
    });

    test('arguments only one side added stay arguments', () {
      expect(
        _keepBoth(
          _page(['title: "Harbor"', '// mine']),
          _page(['title: "Harbor",', 'kind: "place"']),
        ),
        _page(['title: "Harbor",', '// mine', 'kind: "place",']),
      );
      expect(
        _keepBoth(
          _page(['title: "Harbor",', 'date: none,', 'aliases: (),']),
          _page(['title: "Harbor",', 'kind: "place",', 'aliases: (),']),
        ),
        _page([
          'title: "Harbor",',
          'date: none,',
          'kind: "place",',
          'aliases: (),',
        ]),
      );
      const start = '#show: tylog.note.with(';
      expect(
        _keepBoth(
          '$start id: "a", title: "A")\n',
          '$start id: "a", date: none, title: "B")\n',
        ),
        '$start id: "a", date: none, title: "A")\n'
        '// title: "B" (from Nextcloud)\n',
      );
    });

    test('nested keys', () {
      expect(
        _keepBoth(
          _page(['properties: (', '  "status": "read",', '  "pages": 3', '),']),
          _page([
            'properties: (',
            '  status: "to read",',
            '  "rating": 4,',
            '),',
          ]),
        ),
        _page([
          'properties: (',
          '  "status": "read",',
          '  // status: "to read" (from Nextcloud)',
          '  "pages": 3,',
          '  "rating": 4,',
          '),',
        ]),
      );
      expect(
        _keepBoth(
          _page(['properties: ("status": "read",),']),
          _page(['properties: ("status": "to read", "rating": 4,),']),
        ),
        _page([
          'properties: ("status": "read", "rating": 4,),',
          '// "status": "to read" (from Nextcloud)',
        ]),
      );
    });

    test('a value over several lines, and text that would end a comment', () {
      expect(
        _keepBoth(
          _page(['title: "A",']),
          _page(['title: "B) */ // \\" \n#panic()\u2028#panic()",']),
        ),
        _page([
          'title: "A",',
          '// title: "B) */ // \\" ',
          '// #panic()',
          '// #panic()" (from Nextcloud)',
        ]),
      );
    });

    test('one task changed on both sides', () {
      const a = '- #tylog.task(id: "t1", text: "Buy tea", status: "todo")\n';
      const b = '- #tylog.task(id: "t1", text: "Buy mint", status: "done")\n';
      expect(
        _keepBoth('= Day\n$a', '= Day\n$b'),
        '= Day\n$a// ${b.substring(2, b.length - 1)} (from Nextcloud)\n',
      );
      expect(
        _keepBoth(
          '#tylog.task(\n  id: "t1",\n  text: "Buy tea",\n)\n',
          '#tylog.task(\n  id: "t1",\n  text: "Buy mint",\n)\n',
        ),
        '#tylog.task(\n  id: "t1",\n  text: "Buy tea",\n'
        '  // text: "Buy mint" (from Nextcloud)\n)\n',
      );
    });

    test('a task that moved is there once', () {
      const one = '#tylog.task(id: "t1", text: "One")\n';
      const two = '#tylog.task(id: "t2", text: "Two")\n';
      const changed = '#tylog.task(id: "t2", text: "Second")\n';
      final merged = _keepBoth('$one$two', '$changed$one');
      expect(identifiedCalls(merged).map((item) => item.key), [
        'task t1',
        'task t2',
      ]);
      expect(merged, contains('// ${changed.trim()} (from Nextcloud)\n'));
    });

    test('two different tasks both stay', () {
      const one = '#tylog.task(id: "t1", text: "Same")\n';
      const two = '#tylog.task(id: "t2", text: "Same")\n';
      expect(_keepBoth('= Day\n$one', '= Day\n$two'), '= Day\n$one$two');
      // Over several lines their first and last lines are the same.
      final here = one.replaceAll(RegExp(r'(?<=\()|(?<=,) |(?=\))'), '\n');
      final there = two.replaceAll(RegExp(r'(?<=\()|(?<=,) |(?=\))'), '\n');
      expect(here.split('\n').length, 5);
      expect(_keepBoth('= Day\n$here', '= Day\n$there'), '= Day\n$here$there');
    });

    test('ticking one side of a title gives that title, no comment', () {
      final local = _page(['id: "a",', 'title: "A",', 'date: none,'], 'x\n');
      final remote = _page(['id: "a",', 'title: "B",', 'date: none,'], 'y\n');
      final blocks = conflictBlocks(local, remote);
      String merge(Set<int> unticked) => mergeConflictBlocks(
        blocks,
        unticked: unticked,
        remoteName: 'Nextcloud',
      );
      final here = _of(blocks, ConflictSide.local).toList();
      final there = _of(blocks, ConflictSide.remote).toList();
      expect(merge({here.first}), remote.replaceFirst('y\n', 'x\ny\n'));
      expect(merge({there.first}), local.replaceFirst('x\n', 'x\ny\n'));
      expect(merge(here.toSet()), remote);
      expect(merge(there.toSet()), local);
    });

    test('the app still reads and writes a page with such comments', () {
      final merged = _keepBoth(
        _page([
          'id: "a",',
          'date: none,',
          'properties: (',
          '  "status": "read",',
          '  "pages": 3,',
          '),',
          'title: "A"',
        ]),
        _page([
          'id: "a",',
          'date: "2026-12-10",',
          'properties: (',
          '  "status": "to read",',
          '  "pages": 4,',
          '),',
          'title: "B"',
        ]),
      );
      final note = scanNote('notes/a.typ', merged);
      expect((note.title, note.date), ('A', null));
      expect(note.properties, {'status': 'read', 'pages': 3});
      var written = replaceNoteFields(merged, {'kind': '"place"'});
      written = replaceNoteProperty(written, 'pages', 5);
      written = replaceNoteProperty(written, 'rating', 4);
      final after = scanNote('notes/a.typ', written);
      expect(after.kind, 'place');
      expect(after.properties, {'status': 'read', 'pages': 5, 'rating': 4});
      final names = _argumentNames(_header(written));
      expect(names.toSet().length, names.length);
      for (final other in ['"B"', '"2026-12-10"', '"to read"', '"pages": 4']) {
        expect(written, contains(other));
      }
    });

    /// A random page with a header and tasks, and the values it holds.
    (String, List<String>) randomPage(Random random, String side) {
      final values = <String>[];
      var count = 0;
      String string() {
        final value =
            '$side${count++}${const ['', ' // x', ' */ )', ' (', ', b: 1', '\\"', '\nnext', '\u2028#x', ' https://a.b/c'][random.nextInt(9)]}';
        values.addAll(value.split(RegExp('[\n\u2028]')));
        return '"$value"';
      }

      String list() {
        final items = [for (var i = random.nextInt(4); i > 0; i--) string()];
        return items.isEmpty ? '()' : '(${items.join(', ')},)';
      }

      String join(List<String> parts, String indent) {
        final comma = random.nextBool() ? ',' : '';
        return random.nextBool()
            ? '(${parts.join(', ')}$comma)'
            : '(\n$indent  ${parts.join(',\n$indent  ')}$comma\n$indent)';
      }

      List<String> some(Map<String, String Function()> all) => [
        for (final entry in all.entries)
          if (random.nextInt(4) > 0) '${entry.key}: ${entry.value()}',
      ]..shuffle(random);
      String dictionary() {
        final parts = some({'"status"': string, 'rating': string});
        return parts.isEmpty ? '(:)' : join(parts, '  ');
      }

      final header = join([
        'id: "same"',
        ...some({
          'title': string,
          'kind': string,
          'date': () => random.nextBool() ? 'none' : string(),
          'tags': list,
          'properties': dictionary,
        }),
      ], '');
      final tasks = [
        for (final id in ['t1', 't2', 't3', '$side-own'])
          if (random.nextInt(4) > 0)
            '#tylog.task${join([
              'id: "$id"',
              'text: ${string()}',
              ...some({'due': string, 'assignees': list, 'properties': dictionary}),
            ], '')}\n',
      ]..shuffle(random);
      return (
        '$_import#show: tylog.note.with$header\n= Day\n${tasks.join('- x\n')}',
        values,
      );
    }

    test('random pages: every name once, every value of both sides', () {
      final random = Random(20261223);
      for (var i = 0; i < 3000; i++) {
        final (local, here) = randomPage(random, 'here');
        final (remote, there) = randomPage(random, 'there');
        final merged = _keepBoth(local, remote);
        final reason = '$local\n--- remote\n$remote\n--- merged\n$merged';
        final calls = identifiedCalls(merged);
        expect(calls.map((item) => item.key).toSet(), {
          for (final side in [local, remote])
            for (final item in identifiedCalls(side)) item.key,
        }, reason: reason);
        for (final item in calls) {
          final names = _argumentNames(item.call.source);
          expect(names.toSet().length, names.length, reason: reason);
        }
        for (final value in [...here, ...there]) {
          expect(merged, contains(value), reason: reason);
        }
        final blocks = conflictBlocks(local, remote);
        for (final (dropped, side) in [
          (ConflictSide.remote, local),
          (ConflictSide.local, remote),
        ]) {
          expect(
            mergeConflictBlocks(
              blocks,
              unticked: _of(blocks, dropped),
              remoteName: 'Nextcloud',
            ),
            side,
            reason: reason,
          );
        }
      }
    });

    test('random pages open in Typst', () async {
      final storage = await _vault();
      final random = Random(12);
      for (var i = 0; i < 25; i++) {
        final (local, _) = randomPage(random, 'here');
        final (remote, _) = randomPage(random, 'there');
        final merged = _keepBoth(local, remote);
        expect(
          await typstReadsPage(storage, 'notes/a.typ', merged),
          isTrue,
          reason: '$local\n--- remote\n$remote\n--- merged\n$merged',
        );
      }
    });

    testWidgets('a merged page compiles', (tester) async {
      final merged = _keepBoth(
        _page(['title: "A",', 'tags: ("sea",),']),
        _page(['title: "B",', 'tags: ("tea",),', 'kind: "place"']),
      );
      await expectTypstCompiles(tester, merged.substring(_import.length));
    });
  });

  test('the page check notices what Typst refuses', () async {
    final storage = await _vault();
    Future<bool> reads(String text) =>
        typstReadsPage(storage, 'notes/Harbor.typ', text);
    expect(await reads(_page(['title: "A",'])), isTrue);
    expect(await reads(_page(['title: "A",', 'title: "B",'])), isFalse);
    expect(await reads('$_import#show: tylog.note.with(title: "A"\n'), isFalse);
    expect(await reads('$_import#tylog.task(id: "a", id: "b")\n'), isFalse);
    // A picture that has not synced yet is no reason to refuse.
    expect(await reads('#image("/assets/map.png")\n'), isTrue);
  });

  group('the conflict screen', () {
    /// Opens the screen; the returned function gives what it popped.
    Future<ConflictDecision? Function()> open(
      WidgetTester tester, {
      String path = 'notes/Harbor.typ',
      String? local = _local,
      String? remote = _remote,
      int? localBytes = 3000,
      int? remoteBytes = 5000,
      bool remoteExists = true,
      Future<bool> Function(String text)? readsAsPage,
    }) async {
      ConflictDecision? decision;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => decision = await showDialog(
                context: context,
                builder: (_) => SyncConflictDialog(
                  path: path,
                  localText: local,
                  remoteText: remote,
                  localBytes: localBytes,
                  remoteBytes: remoteBytes,
                  remoteExists: remoteExists,
                  readsAsPage: readsAsPage ?? (_) async => true,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return () => decision;
    }

    Future<void> tap(WidgetTester tester, String label) async {
      final finder = find.text(label, findRichText: true);
      if (finder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    /// From the two cards to the differences.
    Future<void> look(WidgetTester tester) async {
      await tap(
        tester,
        find.textContaining('Show the ').evaluate().isEmpty
            ? 'Show the 2 differences'
            : tester.widget<Text>(find.textContaining('Show the ')).data!,
      );
    }

    testWidgets('the title fits with large text and the field has a name', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(390, 2400)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester);
      final title = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.byType(AppBar), matching: find.text('Harbor')),
      );
      expect(title.didExceedMaxLines, isFalse);
      await look(tester);
      await tap(tester, 'Edit the text myself');
      expect(find.widgetWithText(TextField, 'Text to keep'), findsOneWidget);
      expect(find.textContaining('Only the text below'), findsOneWidget);
    });

    FilledButton button(WidgetTester tester) => tester.widget(
      find.byWidgetPredicate((widget) => widget is FilledButton),
    );

    testWidgets('one tap keeps the other side, with no box to tick', (
      tester,
    ) async {
      final result = await open(tester);
      expect(find.textContaining('changed in two places'), findsOneWidget);
      expect(find.textContaining('bytes'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('Nextcloud'), findsOneWidget);
      expect(find.text('This device'), findsOneWidget);
      expect(find.textContaining('Older versions'), findsOneWidget);
      await tap(tester, 'Keep the one from Nextcloud');
      expect(result(), (
        resolution: SyncConflictResolution.keepRemote,
        text: null,
      ));
    });

    testWidgets('the second button keeps this device\'s', (tester) async {
      final result = await open(tester);
      await tap(tester, 'Keep the one on this device instead');
      expect(result(), (
        resolution: SyncConflictResolution.keepLocal,
        text: null,
      ));
    });

    testWidgets('the newer copy is the main button and says so', (
      tester,
    ) async {
      ConflictDecision? decision;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => decision = await showDialog(
                context: context,
                builder: (_) => SyncConflictDialog(
                  path: 'notes/20261220-plan.typ',
                  title: 'Plan',
                  localText: _local,
                  remoteText: _remote,
                  localBytes: 1,
                  remoteBytes: 1,
                  remoteExists: true,
                  readsAsPage: (_) async => true,
                  localTime: DateTime(2026, 12, 27, 9),
                  remoteTime: DateTime(2026, 12, 26, 15, 21),
                  remoteName: 'studio-mac.local',
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tap(tester, 'open');
      expect(find.text('Plan'), findsOneWidget);
      expect(find.text('This device · newer'), findsOneWidget);
      expect(find.text('Studio-mac'), findsOneWidget);
      expect(find.textContaining('.local'), findsNothing);
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byType(FilledButton),
                matching: find.byType(Text),
              ),
            )
            .data,
        'Keep the one on this device',
      );
      await tap(tester, 'Keep the one on this device');
      expect(decision!.resolution, SyncConflictResolution.keepLocal);
    });

    testWidgets('three changed numbers are three rows in plain words', (
      tester,
    ) async {
      String board(List<int> open) => _page(
        ['title: "Plan",'],
        [
          for (final (i, count) in open.indexed) ...[
            '#tylog.goal(',
            '  id: "g$i",',
            '  properties: (exit: "Goal $i is \\"done\\"; release", '
                'open-items: "$count"),',
            ')',
            'Text of goal $i.',
          ],
        ].map((line) => '$line\n').join(),
      );
      final result = await open(
        tester,
        local: board([19, 35, 58]),
        remote: board([16, 40, 61]),
      );
      expect(find.textContaining('3 places differ'), findsOneWidget);
      await tap(tester, 'Show the 3 differences');
      expect(find.text('3 differences'), findsOneWidget);
      expect(
        find.textContaining('properties:', findRichText: true),
        findsNothing,
      );
      expect(find.byType(Checkbox), findsNothing);
      expect(
        find.text('…0 is done; release, open-items: 19 16', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('From Nextcloud · kept'), findsNWidgets(3));
      // A tap takes this device's number in that one place.
      await tap(tester, '…1 is done; release, open-items: 35 40');
      expect(find.text('From this device · kept'), findsOneWidget);
      expect(
        find.text('…1 is done; release, open-items: 40 35', findRichText: true),
        findsOneWidget,
      );
      await tap(tester, 'Save this version');
      expect(result()!.resolution, SyncConflictResolution.merge);
      expect(result()!.text, board([16, 35, 61]));
    });

    testWidgets('a name inside a sentence keeps its small letter', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SyncConflictDialog(
            path: 'notes/Harbor.typ',
            localText: _local,
            remoteText: _remote,
            localBytes: 1,
            remoteBytes: 1,
            remoteExists: true,
            readsAsPage: (_) async => true,
            remoteName: 'the server',
          ),
        ),
      );
      expect(find.text('The server'), findsOneWidget);
      expect(find.text('Keep the one from the server'), findsOneWidget);
      expect(find.textContaining('from The server'), findsNothing);
      await look(tester);
      expect(find.text('From the server · kept'), findsOneWidget);
      expect(find.text('Only from the server · kept'), findsOneWidget);
    });

    testWidgets('Back leaves the differences and the choice is still one tap', (
      tester,
    ) async {
      final result = await open(tester);
      await look(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.textContaining('Which one do you want?'), findsOneWidget);
      await tap(tester, 'Keep the one from Nextcloud');
      expect(result()!.resolution, SyncConflictResolution.keepRemote);
    });

    /// The differences, with every line of both copies kept.
    Future<void> everything(WidgetTester tester) async {
      await look(tester);
      await tap(tester, 'Keep everything from both');
    }

    testWidgets('everything from both saves the lines of both copies', (
      tester,
    ) async {
      final result = await open(tester);
      await everything(tester);
      // What is kept is not struck through.
      expect(find.text('Both kept'), findsOneWidget);
      expect(find.textContaining('From Nextcloud'), findsNothing);
      for (final row in tester.widgetList<RichText>(find.byType(RichText))) {
        row.text.visitChildren((span) {
          expect(span.style?.decoration, isNot(TextDecoration.lineThrough));
          return true;
        });
      }
      await tap(tester, 'Save this version');
      expect(result()!.resolution, SyncConflictResolution.merge);
      final saved = _lines(result()!.text!);
      expect(saved, containsAll(_lines(_local)));
      expect(saved, containsAll(_lines(_remote)));
    });

    /// Taps [label] and answers the screen's questions with the real check.
    Future<ConflictDecision? Function()> openChecked(
      WidgetTester tester,
      String local,
      String remote,
      List<(String, Completer<bool>)> asked,
    ) => open(
      tester,
      local: local,
      remote: remote,
      readsAsPage: (text) {
        final answer = Completer<bool>();
        asked.add((text, answer));
        return answer.future;
      },
    );

    Future<void> tapAndCheck(
      WidgetTester tester,
      String label,
      List<(String, Completer<bool>)> asked,
    ) async {
      await tester.tap(find.text(label));
      await tester.pump();
      while (asked.isNotEmpty) {
        expect(button(tester).onPressed, isNull);
        final (text, answer) = asked.removeAt(0);
        final reads = await tester.runAsync(
          () async => typstReadsPage(await _vault(), 'notes/Harbor.typ', text),
        );
        answer.complete(reads!);
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    final refused = find.textContaining("can't be joined safely");

    testWidgets('everything from two titles saves one title and a comment', (
      tester,
    ) async {
      final asked = <(String, Completer<bool>)>[];
      final result = await openChecked(
        tester,
        _page(['title: "Harbor",']),
        _page(['title: "Old harbor",']),
        asked,
      );
      await everything(tester);
      await tapAndCheck(tester, 'Save this version', asked);
      expect(result()!.resolution, SyncConflictResolution.merge);
      final saved = result()!.text!;
      expect(_argumentNames(_header(saved)), ['title']);
      expect(saved, contains('\n  title: "Harbor",\n'));
      expect(saved, contains('// title: "Old harbor" (from Nextcloud)\n'));
    });

    testWidgets('a result Typst can not read is not saved', (tester) async {
      final asked = <(String, Completer<bool>)>[];
      final result = await openChecked(
        tester,
        '= Harbor\n#[one\n]\n',
        '= Harbor\n#[two\n]\n',
        asked,
      );
      await everything(tester);
      await tapAndCheck(tester, 'Save this version', asked);
      expect(refused, findsOneWidget);
      expect(find.byType(SyncConflictDialog), findsOneWidget);
      expect(result(), isNull);
      expect(button(tester).onPressed, isNull);
      // Keeping one side is still possible.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tap(tester, 'Keep the one on this device instead');
      expect(result()!.resolution, SyncConflictResolution.keepLocal);
    });

    testWidgets('edited text is checked too', (tester) async {
      final asked = <(String, Completer<bool>)>[];
      final result = await openChecked(tester, _local, _remote, asked);
      await look(tester);
      await tap(tester, 'Edit the text myself');
      await tester.enterText(
        find.byType(TextField),
        _page(['title: "A",', 'title: "B",']),
      );
      await tester.pumpAndSettle();
      await tapAndCheck(tester, 'Save this version', asked);
      expect(refused, findsOneWidget);
      expect(result(), isNull);
      await tester.enterText(find.byType(TextField), _page(['title: "A",']));
      await tester.pumpAndSettle();
      expect(refused, findsNothing);
      await tapAndCheck(tester, 'Save this version', asked);
      expect(result()!.text, _page(['title: "A",']));
    });

    testWidgets('a page that was unreadable before can be saved', (
      tester,
    ) async {
      final asked = <(String, Completer<bool>)>[];
      final result = await openChecked(
        tester,
        '= Harbor\n#[one\n',
        '= Harbor\ntwo\n',
        asked,
      );
      await everything(tester);
      await tapAndCheck(tester, 'Save this version', asked);
      expect(result()!.text, '= Harbor\n#[one\ntwo\n');
    });

    testWidgets('a tap on lines only one side has takes or leaves them', (
      tester,
    ) async {
      final result = await open(tester);
      await look(tester);
      // The other side is taken at first: its added line is in.
      expect(find.text('Only from Nextcloud · kept'), findsOneWidget);
      await tap(tester, '- new here');
      expect(find.text('Only from Nextcloud · left out'), findsOneWidget);
      await tap(tester, 'Save this version');
      expect(result()!.resolution, SyncConflictResolution.merge);
      expect(result()!.text, '= Harbor\n- one\n- lunch with Mara\n- last\n');
    });

    testWidgets('a result that is one side keeps that side', (tester) async {
      final result = await open(tester);
      await look(tester);
      await tap(tester, 'Save this version');
      expect(result(), (
        resolution: SyncConflictResolution.keepRemote,
        text: null,
      ));
    });

    testWidgets('closing with X decides nothing', (tester) async {
      final result = await open(tester);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(SyncConflictDialog), findsNothing);
      expect(result(), isNull);
    });

    testWidgets('edited text is what gets saved', (tester) async {
      final result = await open(tester);
      await everything(tester);
      await tap(tester, 'Edit the text myself');
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(
        field.controller!.text,
        mergeConflictBlocks(conflictBlocks(_local, _remote)),
      );
      await tester.enterText(find.byType(TextField), 'by hand\n');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save this version'));
      await tester.pumpAndSettle();
      expect(result(), (
        resolution: SyncConflictResolution.merge,
        text: 'by hand\n',
      ));
    });

    testWidgets('two JSON files are not joined into a broken one', (
      tester,
    ) async {
      final result = await open(
        tester,
        path: '_system/boards.json',
        local: '{\n"a": 1\n}\n',
        remote: '{\n"a": 2,\n"b": 3\n}\n',
      );
      await everything(tester);
      expect(button(tester).onPressed, isNull);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tap(tester, 'Keep the one from Nextcloud');
      expect(result()!.resolution, SyncConflictResolution.keepRemote);
    });

    testWidgets('a deleted side asks, with nothing chosen beforehand', (
      tester,
    ) async {
      final result = await open(
        tester,
        remote: null,
        remoteBytes: null,
        remoteExists: false,
      );
      expect(button(tester).onPressed, isNull);
      expect(find.textContaining('3 KB'), findsNWidgets(2));
      await tester.tap(find.text('Delete the page here too'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete the page'));
      await tester.pumpAndSettle();
      expect(result(), (
        resolution: SyncConflictResolution.keepRemote,
        text: null,
      ));
    });

    testWidgets('files that are not text name what each choice loses', (
      tester,
    ) async {
      final result = await open(
        tester,
        path: 'assets/map.png',
        local: null,
        remote: null,
      );
      expect(button(tester).onPressed, isNull);
      expect(
        find.text('The version on Nextcloud is lost\n3 KB'),
        findsOneWidget,
      );
      expect(
        find.text('The version on this device is lost\n5 KB'),
        findsOneWidget,
      );
      await tester.tap(find.text("Keep this device's file"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save this version'));
      await tester.pumpAndSettle();
      expect(result()!.resolution, SyncConflictResolution.keepLocal);
    });
  });
}
