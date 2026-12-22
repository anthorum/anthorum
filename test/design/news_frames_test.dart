import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/news/news_desk_actions.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/record_peek.dart';
import 'package:anthorum/widgets/app_icons.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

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

void main() {
  for (final frame in [
    'news_peek',
    'news_peek_edit',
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
          onOpenPath: (_) {},
          recordActions: (_, _) => NewsDeskActions(
            storage: storage,
            record: 'r0',
            path: path,
            kind: news ? newsItemKind : channelKind,
            owner: 'amadora-news',
            properties: news
                ? {'status': 'pending'}
                : {'status': 'watching', 'monitor': 'true'},
          ),
        );
        await tester.pumpAndSettle();
        // The outbox, the publish setting and the draft are read from disk,
        // one after the other.
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pumpAndSettle();
        }
        if (frame.endsWith('_removed')) {
          // Remove, then Undo stays in the sheet while the bot is waited on.
          await tester.ensureVisible(
            find.byKey(Key(news ? 'news-skip' : 'channel-remove')),
          );
          await tester.pumpAndSettle();
          // The tap's outbox write is real file I/O.
          await tester.runAsync(() async {
            await tester.tap(
              find.byKey(Key(news ? 'news-skip' : 'channel-remove')),
            );
            for (var i = 0; i < 100; i++) {
              if ((await readNewsDecisions(
                storage,
                'amadora-news',
              )).isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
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
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }

  testWidgets('a decision writes the outbox and then waits', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('news-decide'),
    );
    addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
    final storage = LocalVaultStorage(dir!);
    await tester.pumpWidget(
      MaterialApp(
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
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    // The tap's outbox write is real file I/O.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('news-publish')));
      for (var i = 0; i < 100; i++) {
        if ((await readNewsDecisions(storage, 'amadora-news')).isNotEmpty) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(find.text('Waiting for the bot: Queue'), findsOneWidget);
    final sent = await tester.runAsync(
      () => readNewsDecisions(storage, 'amadora-news'),
    );
    expect(sent!.single.action, 'queue');
    expect(sent.single.record, 'amadora-1');
  });

  testWidgets('a skipped draft is corrected and sent back', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('news-edit'),
    );
    addTearDown(() => tester.runAsync(() => deleteTempDir(dir!)));
    final storage = LocalVaultStorage(dir!);
    // Real file I/O: wait for what it puts on the screen, not for a time.
    Future<void> settle(Finder shown) async {
      for (var i = 0; i < 250 && shown.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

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
    await settle(find.byKey(const Key('news-reopen')));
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
    await settle(find.text('Waiting for the bot: Edit'));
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
}
