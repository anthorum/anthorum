import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_news/src/news_desk_actions.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/record_peek.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// News desk peeks against their FigCraft frames: a pending news item with
/// its decisions, and a channel with its status and roles. Made-up data.
class _Source implements TableSource {
  _Source(this.news);
  final bool news;

  @override
  Future<TableData> load() async => TableData(
    title: news ? 'News items' : 'Channels',
    columns: news
        ? [
            TableColumn(
              'title',
              ColumnType.text,
              label: 'Name',
              readOnly: true,
            ),
            TableColumn(
              'status',
              ColumnType.select,
              label: 'Status',
              options: newsItemStatuses,
            ),
            TableColumn('source', ColumnType.text, label: 'Source'),
          ]
        : [
            TableColumn(
              'title',
              ColumnType.text,
              label: 'Name',
              readOnly: true,
            ),
            TableColumn(
              'platform',
              ColumnType.select,
              label: 'Platform',
              options: ['telegram', 'site'],
            ),
            TableColumn('subscribers', ColumnType.number, label: 'Subscribers'),
          ],
    rows: news
        ? [
            ['Câmara opens a new library', 'pending', 'Example News'],
            ['Road works on the main street', 'published', 'Example News'],
            ['Market moves to Saturday', 'skipped', 'Other News'],
          ]
        : [
            ['Example channel', 'telegram', '1200'],
            ['Example site', 'site', ''],
            ['Another channel', 'telegram', '300'],
          ],
    rowPaths: [
      for (var i = 0; i < 3; i++)
        'notes/records/${news ? 'news-item' : 'channel'}/r$i.typ',
    ],
    lockedRows: {for (var i = 0; i < 3; i++) i: 'owner:amadora-news'},
    fixedColumns: true,
  );
  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

Widget _alone(VaultStorage storage) => MaterialApp(
  theme: anthorumTheme(Brightness.light),
  home: Scaffold(
    body: NewsDeskActions(
      storage: storage,
      record: 'amadora-1',
      kind: newsItemKind,
      owner: 'amadora-news',
      properties: const {'status': 'pending'},
    ),
  ),
);

void main() {
  for (final frame in [
    'news_peek',
    'news_peek_edit',
    'news_peek_menu',
    'channel_peek',
    'news_peek_removed',
    'channel_peek_removed',
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name}', (tester) async {
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final news = !frame.startsWith('channel');
        final dir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('news-frames'),
        );
        addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
        final storage = LocalVaultStorage(dir!);
        const path = 'notes/records/news-item/r0.typ';
        await tester.runAsync(() async {
          await storage.createDirectory('notes/records/news-item');
          await storage.writeText(
            path,
            '#show: tylog.note.with(\n  id: "r0",\n)\n\n'
            'The new library opens on Monday, with longer evening hours.\n'
            '== Source\nThe copied article.\n',
          );
        });
        final controller = DatabaseController(_Source(news));
        await tester.runAsync(controller.load);
        addTearDown(controller.dispose);
        late BuildContext context;
        String? opened;
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: Scaffold(
              body: SafeArea(
                child: Builder(
                  builder: (c) {
                    context = c;
                    return DatabaseScreen(
                      controller: controller,
                      title: news ? 'News items' : 'Channels',
                      icon: news ? AppIcons.newsDesk : AppIcons.channels,
                      initialLayout: ViewLayout.cards,
                      onOpenPath: (_) {},
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        showRecordPeek(
          context,
          controller: controller,
          row: 0,
          onOpenPath: (path) => opened = path,
          recordActions: (_, _) => NewsDeskActions(
            storage: storage,
            record: 'r0',
            path: path,
            kind: news ? newsItemKind : channelKind,
            owner: 'amadora-news',
            properties: news
                ? {
                    'status': 'pending',
                    'source': 'Example News',
                    'drafted_at': '2026-12-07',
                  }
                : {'status': 'watching', 'monitor': 'true'},
          ),
        );
        await tester.pumpAndSettle();
        // The outbox, the publish setting and the draft are read from disk
        // and shown together. A channel peek shows nothing new after it.
        if (news) {
          await settleUntil(
            tester,
            () => find.byKey(const Key('news-draft')).evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();
        }
        if (frame.endsWith('_removed')) {
          // Remove, then Undo stays in the sheet while the bot is waited on.
          if (!news) {
            await tester.ensureVisible(find.byKey(const Key('channel-remove')));
            await tester.pumpAndSettle();
          }
          if (news) {
            await tester.tap(find.byKey(const Key('news-more')));
            await tester.pumpAndSettle();
          }
          // The tap's outbox write is real file I/O; Undo shows after it.
          await tester.runAsync(
            () => tester.tap(
              find.byKey(Key(news ? 'news-skip' : 'channel-remove')),
            ),
          );
          await settleUntil(
            tester,
            () => find.byKey(const Key('news-undo')).evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();
        }
        if (frame == 'news_peek_menu') {
          await tester.tap(find.byKey(const Key('news-more')));
          await tester.pumpAndSettle();
        }
        if (frame == 'news_peek_edit') {
          await tester.tap(find.byKey(const Key('news-edit')));
          await tester.pumpAndSettle();
        }
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          // The menu lies over the sheet, so their texts interleave by height.
          unordered: frame == 'news_peek_menu'
              ? const {
                  'Already posted',
                  'Report a mistake…',
                  'Skip this story',
                  'Open page',
                }
              : const {},
        );
        expect(result.ok, isTrue, reason: result.toString());
        if (news) {
          // Status and source are told above the text, not in rows.
          for (final row in ['Status', 'Source']) {
            expect(
              find.descendant(
                of: find.byType(AppSheet),
                matching: find.text(row),
              ),
              findsNothing,
            );
          }
        }
        if (frame == 'news_peek_menu') {
          await tester.tap(find.byKey(const Key('peek-open-page')));
          await tester.pumpAndSettle();
          expect(opened, path);
        }
      });
    }
  }

  testWidgets('a decision writes the outbox and then waits', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('news-decide'),
    );
    addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
    final storage = LocalVaultStorage(dir!);
    await tester.pumpWidget(_alone(storage));
    expect(find.text("Goes out at the bot's next slot."), findsOneWidget);
    // Off, Publish queues: the menu has no second way to do it.
    await tester.tap(find.byKey(const Key('news-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('news-skip')), findsOneWidget);
    expect(find.byKey(const Key('news-queue')), findsNothing);
    await tester.tap(find.byKey(const Key('news-more')));
    await tester.pumpAndSettle();
    // The tap's outbox write is real file I/O.
    await tester.runAsync(
      () => tester.tap(find.byKey(const Key('news-publish'))),
    );
    await settleUntil(
      tester,
      () => find
          .text('Waiting for the bot: Put in the queue')
          .evaluate()
          .isNotEmpty,
    );
    expect(find.text('Waiting for the bot: Put in the queue'), findsOneWidget);
    final sent = await tester.runAsync(
      () => readNewsDecisions(storage, 'amadora-news'),
    );
    expect(sent!.single.action, 'queue');
    expect(sent.single.record, 'amadora-1');
  });

  for (final (keys, action, reason) in [
    (['news-duplicate'], 'duplicate', null),
    (['news-error', 'news-error-location'], 'error', 'location'),
    (['news-skip'], 'skip', null),
    (['news-queue'], 'queue', null),
    (<String>[], 'publish', null),
  ]) {
    testWidgets('post at once on: $action is sent', (tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('news-now'),
      );
      addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
      final storage = LocalVaultStorage(dir!);
      await tester.runAsync(() => setNewsPublishMode(storage, 'now'));
      await tester.pumpWidget(_alone(storage));
      await settleUntil(
        tester,
        () => find.text('Goes out right away.').evaluate().isNotEmpty,
      );
      if (keys.isNotEmpty) {
        await tester.tap(find.byKey(const Key('news-more')));
        await tester.pumpAndSettle();
        for (final key in keys.take(keys.length - 1)) {
          await tester.tap(find.byKey(Key(key)));
          await tester.pumpAndSettle();
        }
      }
      await tester.runAsync(
        () => tester.tap(
          find.byKey(Key(keys.isEmpty ? 'news-publish' : keys.last)),
        ),
      );
      await settleUntil(
        tester,
        () => find.textContaining('Waiting for the bot').evaluate().isNotEmpty,
      );
      final sent = await tester.runAsync(
        () => readNewsDecisions(storage, 'amadora-news'),
      );
      expect((sent!.single.action, sent.single.reason), (action, reason));
    });
  }

  testWidgets('a skipped draft is corrected and sent back', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('news-edit'),
    );
    addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
    final storage = LocalVaultStorage(dir!);
    await tester.runAsync(
      () => storage.writeText(
        'r.typ',
        'A draft with a tyop in it.\n\\#city\n\nSource: https://n.example/a\n',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: NewsDeskActions(
              storage: storage,
              record: 'amadora-1',
              path: 'r.typ',
              kind: newsItemKind,
              owner: 'amadora-news',
              properties: const {'status': 'skipped', 'reason': 'error:typo'},
            ),
          ),
        ),
      ),
    );
    // Real file I/O: wait for what it puts on the screen.
    await settleUntil(
      tester,
      () => find.byKey(const Key('news-reopen')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('news-reopen')), findsOneWidget);
    await tester.tap(find.byKey(const Key('news-edit')));
    await tester.pump();
    final field = find.byKey(const Key('news-edit-text'));
    expect(
      tester.widget<TextField>(field).controller!.text,
      'A draft with a tyop in it.\n#city',
    );
    await tester.enterText(field, 'A draft with a typo in it.\n#city');
    await tester.pump();
    await tester.runAsync(
      () => tester.tap(find.byKey(const Key('news-edit-publish'))),
    );
    await settleUntil(
      tester,
      () => find.text('Waiting for the bot: Edit').evaluate().isNotEmpty,
    );
    expect(find.text('Waiting for the bot: Edit'), findsOneWidget);
    expect(find.textContaining('a typo in it'), findsOneWidget);
    final sent = await tester.runAsync(
      () => readNewsDecisions(storage, 'amadora-news'),
    );
    expect(
      (sent!.single.action, sent.single.text, sent.single.then),
      ('edit', 'A draft with a typo in it.\n#city', 'queue'),
    );
  });

  testWidgets('an open story follows what the bot writes', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('news-follow'),
    );
    addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
    final storage = LocalVaultStorage(dir!);
    Future<void> write(String draft) async => tester.runAsync(
      () => storage.writeText(
        'r.typ',
        '#show: tylog.note.with(\n  id: "r",\n)\n\n$draft\n'
            '== Source\nThe copied article.\n',
      ),
    );
    Future<void> show(Map<String, Object?> properties) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NewsDeskActions(
            storage: storage,
            record: 'r',
            path: 'r.typ',
            kind: newsItemKind,
            owner: 'amadora-news',
            properties: properties,
          ),
        ),
      ),
    );
    await write('The first draft.');
    await show({'status': 'pending'});
    await settleUntil(
      tester,
      () => find.text('The first draft.').evaluate().isNotEmpty,
    );
    await write('The second draft.');
    await show({'status': 'pending'});
    await settleUntil(
      tester,
      () => find.text('The second draft.').evaluate().isNotEmpty,
    );
    expect(find.text('The first draft.'), findsNothing);
  });
}
