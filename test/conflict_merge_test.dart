import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/conflict_merge.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';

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

    FilledButton button(WidgetTester tester) => tester.widget(
      find.byWidgetPredicate((widget) => widget is FilledButton),
    );

    testWidgets('Keep both saves the lines of both copies', (tester) async {
      final result = await open(tester);
      expect(find.text('Harbor, two versions'), findsOneWidget);
      expect(find.textContaining('bytes'), findsNothing);
      await tester.tap(find.text('Keep both'));
      await tester.pumpAndSettle();
      expect(result()!.resolution, SyncConflictResolution.merge);
      final saved = _lines(result()!.text!);
      expect(saved, containsAll(_lines(_local)));
      expect(saved, containsAll(_lines(_remote)));
    });

    testWidgets('an unticked block is left out', (tester) async {
      final result = await open(tester);
      await tester.tap(find.text('- lunch with Mara'));
      await tester.pumpAndSettle();
      expect(find.text('Keep both'), findsNothing);
      await tester.tap(find.text('Save this version'));
      await tester.pumpAndSettle();
      expect(result()!.resolution, SyncConflictResolution.merge);
      expect(
        result()!.text,
        '= Harbor\n- one\n- tea with Ines\n- last\n- new here\n',
      );
    });

    testWidgets('a result that is one side keeps that side', (tester) async {
      final result = await open(tester);
      await tester.tap(find.text('- tea with Ines'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save this version'));
      await tester.pumpAndSettle();
      expect(result(), (
        resolution: SyncConflictResolution.keepRemote,
        text: null,
      ));
    });

    testWidgets('closing with X decides nothing', (tester) async {
      final result = await open(tester);
      await tester.tap(find.text('- lunch with Mara'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(SyncConflictDialog), findsNothing);
      expect(result(), isNull);
    });

    testWidgets('the same lines open on tap', (tester) async {
      await open(tester);
      expect(find.text('= Harbor\n- one'), findsNothing);
      await tester.tap(find.text('2 lines the same'));
      await tester.pumpAndSettle();
      expect(find.text('= Harbor\n- one'), findsOneWidget);
    });

    testWidgets('edited text is what gets saved', (tester) async {
      final result = await open(tester);
      await tester.tap(find.text('Edit the text myself'));
      await tester.pumpAndSettle();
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
      await open(
        tester,
        path: '_system/boards.json',
        local: '{\n"a": 1\n}\n',
        remote: '{\n"a": 2\n}\n',
      );
      expect(button(tester).onPressed, isNull);
      await tester.tap(find.text('"a": 2'));
      await tester.pumpAndSettle();
      expect(button(tester).onPressed, isNotNull);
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
