import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_news/src/news_desk_actions.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/record_peek.dart';

import '../support/load_only_source.dart';
import '../support/memory_vault.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

const _draftText = 'The new library opens on Monday.';
const _typed = 'The new library opens on Tuesday.';
const _question = 'Discard your changes?';
const _notSent = 'Could not send this.';

/// Refuses every write while [refuse] is set.
class _Storage extends LocalVaultStorage {
  _Storage(super.root);
  bool refuse = false;

  @override
  Future<void> writeText(String path, String value) => refuse
      ? Future.error(const FileSystemException('refused'))
      : super.writeText(path, value);
}

class _Source extends LoadOnlySource {
  @override
  Future<TableData> load() async => TableData(
    title: 'News items',
    columns: const [TableColumn('Title', ColumnType.text)],
    rows: const [
      ['First'],
      ['Second'],
    ],
    rowPaths: const ['r0.typ', 'r1.typ'],
    fixedColumns: true,
  );
}

Future<_Storage> _open(WidgetTester tester) async {
  final dir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('news-peek'),
  );
  addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
  final storage = _Storage(dir!);
  await tester.runAsync(() async {
    for (final path in ['r0.typ', 'r1.typ']) {
      await storage.writeText(path, '$_draftText\n');
    }
  });
  final controller = DatabaseController(_Source());
  await controller.load();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRecordPeek(
              context,
              controller: controller,
              row: 0,
              recordActions: (_, path) => NewsDeskActions(
                key: ValueKey(path),
                storage: storage,
                record: path.split('.').first,
                path: path,
                kind: newsItemKind,
                owner: 'example-news',
                properties: const {'status': 'pending'},
              ),
            ),
            child: const Text('Peek'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Peek'));
  await tester.pumpAndSettle();
  await _shown(tester, const Key('news-draft'));
  return storage;
}

Future<void> _shown(WidgetTester tester, Key key) async {
  await settleUntil(tester, () => find.byKey(key).evaluate().isNotEmpty);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester) async {
  await _tap(tester, find.byKey(const Key('news-edit')));
  await tester.enterText(find.byKey(const Key('news-edit-text')), _typed);
  await tester.pumpAndSettle();
}

final _field = find.byKey(const Key('news-edit-text'));

void main() {
  testWidgets('a decision that was not sent is told in the sheet', (
    tester,
  ) async {
    final storage = await _open(tester);
    final line = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.textContaining(_notSent),
    );
    storage.refuse = true;
    await _tap(tester, find.byKey(const Key('news-publish')));
    await settleUntil(tester, () => line.evaluate().isNotEmpty);
    expect(line, findsOneWidget);

    storage.refuse = false;
    await _tap(tester, find.byKey(const Key('news-publish')));
    await settleUntil(
      tester,
      () => find.textContaining('Waiting for').evaluate().isNotEmpty,
    );
    expect(line, findsNothing);
  });

  final ways = <String, Future<void> Function(WidgetTester)>{
    'the handle': (tester) => tester.tap(find.byKey(const Key('sheet-handle'))),
    'Back': (tester) => tester.binding.handlePopRoute(),
    'a tap outside': (tester) => tester.tapAt(const Offset(10, 10)),
    'a drag down': (tester) =>
        tester.fling(find.text('First'), const Offset(0, 500), 2000),
    'Next': (tester) => tester.tap(find.byTooltip('Next record')),
  };
  for (final MapEntry(key: way, value: leave) in ways.entries) {
    testWidgets('a typed correction is not dropped by $way', (tester) async {
      await _open(tester);
      await _type(tester);
      await leave(tester);
      await tester.pumpAndSettle();
      // A drag only does nothing; the other ways ask.
      if (way != 'a drag down') {
        expect(find.text(_question), findsOneWidget);
        await _tap(tester, find.text('Keep editing'));
      }
      expect(find.text(_typed), findsOneWidget);
      expect(find.text('First'), findsOneWidget);
    });
  }

  testWidgets('a correction whose screen goes away is there again', (
    tester,
  ) async {
    final storage = MemoryVault();
    await storage.writeText('r0.typ', '$_draftText\n');
    Widget story() => MaterialApp(
      home: Scaffold(
        body: RecordPeekScope(
          openPage: null,
          unsaved: {},
          child: NewsDeskActions(
            storage: storage,
            record: 'r0',
            path: 'r0.typ',
            kind: newsItemKind,
            owner: 'example-news',
            properties: const {'status': 'pending'},
          ),
        ),
      ),
    );
    await tester.pumpWidget(story());
    await tester.pumpAndSettle();
    await _type(tester);
    // Another place is opened: the panel goes without a question.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(story());
    await tester.pumpAndSettle();
    expect(find.text(_typed), findsOneWidget);
  });

  testWidgets('Discard leaves, and Previous asks too', (tester) async {
    await _open(tester);
    await _tap(tester, find.byTooltip('Next record'));
    await _shown(tester, const Key('news-draft'));
    await _type(tester);
    await _tap(tester, find.byTooltip('Previous record'));
    await _tap(tester, find.text('Discard'));
    expect(find.text('First'), findsOneWidget);
    expect(_field, findsNothing);
  });

  testWidgets('unchanged text closes without a question', (tester) async {
    await _open(tester);
    await _tap(tester, find.byKey(const Key('news-edit')));
    await _tap(tester, find.byTooltip('Next record'));
    expect(find.text('Second'), findsOneWidget);
    await _shown(tester, const Key('news-draft'));
    await _tap(tester, find.byKey(const Key('news-edit')));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(_question), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
  });
}
