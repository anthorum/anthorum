import 'dart:convert';
import 'dart:io';
import 'package:anthorum_ui/surfaces.dart';
import 'package:drift/native.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/retrieval/note_chunk_sync.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/month_calendar.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/screenshots_ocr.dart';
import 'package:anthorum_ui/table/list_shell.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/property_select_chip.dart';
import 'package:anthorum/incoming_day.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:anthorum/widgets/screenshots_settings.dart';
import 'package:anthorum/widgets/work_surface.dart';
import '../support/temp_dir.dart';

const shot = NoteRef(
  id: 'shot-0123456789abcdef',
  path: 'screenshots/2026/10/shot-0123456789abcdef.typ',
  title: 'Saved screen',
  kind: 'screenshot',
  date: '2026-10-04',
  outgoingLinks: [],
  properties: {
    'captured_at': '2026-10-04T09:07:00',
    'status': 'inbox',
    'source_app': 'Browser',
    'keywords': ['flutter'],
  },
);
const kept = NoteRef(
  id: 'shot-fedcba9876543210',
  path: 'screenshots/2026/09/shot-fedcba9876543210.typ',
  title: 'Kept screen',
  kind: 'screenshot',
  date: '2026-09-03',
  outgoingLinks: [],
  properties: {'status': 'kept', 'source_app': 'Editor'},
);
const article = NoteRef(
  id: 'article',
  path: 'articles/a.typ',
  title: 'Article',
  kind: 'article',
  date: '2026-10-04',
  outgoingLinks: [],
);
VaultIndex get index => VaultIndex(
  notesByPath: {
    for (final n in [shot, kept, article]) n.path: n,
  },
  backlinksByTarget: const {},
  tasks: const [],
);

void main() {
  monthCalendarCurrentDayTests();
  TestWidgetsFlutterBinding.ensureInitialized();
  test('screenshot Description is extracted, cached and rederived', () {
    const source =
        '#show: tylog.note.with(id: "shot", title: "capture.png", '
        'kind: "screenshot")\n'
        '= Description\r\nA saved \\#screen. Second sentence.\r\n'
        '= OCR\nOther text';
    final note = scanNote('screenshots/shot.typ', source);
    expect(note.screenshotDescription, 'A saved #screen. Second sentence.');
    final cached = NoteRef.fromJson(
      note.toJson(),
    ).copyWith(queryFacts: {'tags': [], 'links': [], 'dates': []});
    expect(cached.screenshotDescription, note.screenshotDescription);
    expect(
      rederiveNote(
        cached,
        source.replaceFirst('A saved', 'An updated'),
        '1:1',
        1,
      )?.screenshotDescription,
      'An updated #screen. Second sentence.',
    );
    expect(
      rederiveNote(
        cached,
        source.replaceFirst('Description', 'Details'),
        '1:1',
        1,
      )?.screenshotDescription,
      isEmpty,
    );
    expect(
      scanNote(
        'screenshots/shot.typ',
        source.replaceFirst('screenshot', 'note'),
      ).screenshotDescription,
      isEmpty,
    );
  });

  testWidgets('square screenshot card overlays meaningful titles and metadata', (
    tester,
  ) async {
    final longSentence = List.filled(20, 'word').join(' ');
    final cases = [
      (
        'Chosen title',
        'Description ignored.',
        'Browser',
        '2026-10-04T00:42:00',
        'Chosen title',
        '00:42 · Browser',
      ),
      (
        'Screenshot_20261004',
        'First sentence. Second sentence.',
        '',
        '2026-10-04T00:42:00',
        'First sentence.',
        '00:42',
      ),
      (
        'capture.JPG',
        'First sentence! Second sentence.',
        '  ',
        '2026-10-04T00:42:00',
        'First sentence!',
        '00:42',
      ),
      (
        'capture.webp',
        longSentence,
        '',
        '2026-10-04T00:42:00',
        '${longSentence.substring(0, 59)}…',
        '00:42',
      ),
      ('Screenshot', '', '', '2026-10-04T00:42:00', 'Screenshot', '00:42'),
      ('IMG_20261004', '', '', '2026-10-04T00:42:00', 'IMG_20261004', '00:42'),
      ('capture.png', '', '', '2026-10-04T00:42:00', 'Screenshot', '00:42'),
      ('capture.png', '', null, '2026-10-04T00:42:00', 'Screenshot', '00:42'),
      ('', '', ' Browser ', null, 'Screenshot', 'Browser'),
      ('capture.png', '', '', 'invalid', 'Screenshot', ''),
      ('capture.png', '', null, null, 'Screenshot', ''),
      ('capture.png', '   ', '', null, 'Screenshot', ''),
    ];
    for (final (title, description, app, captured, expectedTitle, metadata)
        in cases) {
      final note = shot.copyWith(
        title: title,
        screenshotDescription: description,
        properties: {'source_app': app, 'captured_at': captured},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LibraryView(
              key: UniqueKey(),
              initialTab: Surface.libraryScreenshots,
              imageResolver: (_) async => base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
              ),
              index: VaultIndex(
                notesByPath: {note.path: note},
                backlinksByTarget: const {},
              ),
              calendar: const [],
              dayMarks: (daily: <String>{}, refs: <String>{}),
              progressByPath: const {},
              onOpenPath: (_) {},
              onOpenDay: (_) {},
              onSetTaskStatus: (_, _) async {},
              onSetReadStatus: (_, _) async {},
              onSetRelevance: (_, _) async {},
              onCreateNote: (_) {},
              onCreateEntity: () {},
              onImportMarkdownArticles: () async {},
              onReadPath: (_) {},
              onDeleteArticle: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey(note.path));
      final titleFinder = find.descendant(
        of: card,
        matching: find.text(expectedTitle),
      );
      final subtitleFinder = find.descendant(
        of: card,
        matching: find.text(metadata),
      );
      final showTitle =
          expectedTitle != 'Screenshot' && expectedTitle != 'IMG_20261004';
      expect(
        titleFinder,
        showTitle ? findsOneWidget : findsNothing,
        reason: title,
      );
      expect(subtitleFinder, findsOneWidget, reason: title);
      if (showTitle) {
        final text = tester.widget<Text>(titleFinder);
        expect(text.maxLines, 2);
        expect(text.overflow, TextOverflow.ellipsis);
        expect(text.style?.color, Colors.white);
      }
      final metadataText = tester.widget<Text>(subtitleFinder);
      expect(metadataText.maxLines, 1);
      expect(metadataText.overflow, TextOverflow.ellipsis);
      expect(metadataText.style?.color, Colors.white);
      final tile = tester.getRect(card);
      expect(tile.height, closeTo(tile.width, 0.01));
      final image = find.descendant(of: card, matching: find.byType(Image));
      expect(tester.getRect(image), tile);
      expect(tester.widget<Image>(image).fit, BoxFit.cover);
      final cardWidget = tester.widget<Card>(card);
      expect(cardWidget.clipBehavior, Clip.antiAlias);
      expect(cardWidget.shape, isA<RoundedRectangleBorder>());
      final gradient = find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).gradient is LinearGradient,
        ),
      );
      final decoration =
          tester.widget<DecoratedBox>(gradient).decoration as BoxDecoration;
      final colors = (decoration.gradient! as LinearGradient).colors;
      expect(colors, [Colors.transparent, const Color(0x99000000)]);
      final gradientRect = tester.getRect(gradient);
      // The full dark part covers the text from its first line on.
      final stops = (decoration.gradient! as LinearGradient).stops!;
      final firstLine = tester.getRect(
        showTitle ? titleFinder : subtitleFinder,
      );
      expect(
        gradientRect.top + gradientRect.height * stops.last,
        lessThanOrEqualTo(firstLine.top),
      );
      expect(gradientRect.bottom, tile.bottom);
      expect(tile.contains(tester.getRect(subtitleFinder).bottomRight), isTrue);
      final actions = tester.widget<ListActionsButton>(
        find.descendant(of: card, matching: find.byType(ListActionsButton)),
      );
      expect(actions.style?.shape?.resolve({}), isA<CircleBorder>());
      expect(
        actions.style?.backgroundColor?.resolve({}),
        const Color(0x66000000),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Screenshot actions'));
      await tester.pumpAndSettle();
      expect(
        find.text(expectedTitle),
        showTitle ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }
  });

  test('phone request writes only syncable system state', () async {
    final dir = await Directory.systemTemp.createTemp('screenshots-request-');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText('daily/2026/10/2026-10-04.typ', 'original daily');
    await requestScreenshotsRun(storage, now: DateTime.utc(2026, 10, 4, 12));
    expect(
      jsonDecode(
        await storage.readText('_system/screenshots/run-request.json'),
      ),
      {'requested_at': '2026-10-04T12:00:00.000Z'},
    );
    expect(
      await storage.readText('daily/2026/10/2026-10-04.typ'),
      'original daily',
    );
    expect(
      (await storage.list(
        recursive: true,
      )).where((e) => !e.isDirectory && isSyncableVaultPath(e.path)),
      hasLength(2),
    );
  });
  test(
    'OCR text and keywords reach FTS and semantic chunks through ordinary notes',
    () async {
      final db = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const source =
          '#show: tylog.note.with(id: "shot-0123456789abcdef", title: "Saved screen", kind: "screenshot", date: "2026-10-04", properties: (status: "inbox", keywords: ("quasar",)))\nOCR nebula';
      final saved = await persistNoteSource(
        database: db,
        path: shot.path,
        source: source,
        updatedAtMs: 1,
      );
      final dir = await Directory.systemTemp.createTemp('screenshots-words-');
      addTearDown(() => deleteTempDir(dir));
      final storage = LocalVaultStorage(dir);
      await storage.writeText(shot.path, source);
      final words = await PkmsSearchIndex.buildStorage(
        storage,
        await scanVaultStorage(storage, force: true),
      );
      expect(words.search('nebula').map((hit) => hit.id), [shot.id]);
      expect(words.search('quasar').map((hit) => hit.id), [shot.id]);
      await syncNoteChunks(db, {
        shot.path: (title: saved.node.title, text: saved.node.content),
      });
      final chunks = await db.pendingChunks();
      expect(chunks, isNotEmpty);
      expect(chunks.map((c) => c.content).join(' '), contains('nebula'));
      expect(chunks.map((c) => c.content).join(' '), contains('quasar'));
    },
  );
  test('screenshot stages and asset path use the producer contract', () {
    expect(screenshotStatusOptions, ['inbox', 'kept', 'acted', 'archived']);
    expect(screenshotStatusStage(null), 'inbox');
    expect(screenshotStatusStage('read'), 'inbox');
    expect(screenshotStatusStage('acted'), 'acted');
    expect(
      screenshotAssetPath(shot),
      'assets/screenshots/2026/10/shot-0123456789abcdef.webp',
    );
    expect(screenshotAssetPath(article), isNull);
    // What the owner of a shared space sent back shows the picture sent.
    final back = scanNote(
      'mine/screenshots/menu-0a1b2c.typ',
      '#import "/_system/anthorum.typ" as anthorum\n'
          '#show: anthorum.note.with(\n  id: "drop-menu-0a1b2c",\n'
          '  title: "Menu",\n  kind: "screenshot",\n)\n\n'
          '#anthorum.attachment("/mine/screenshots/menu-0a1b2c.JPG", '
          'kind: "image")[Picture]\n',
    );
    expect(screenshotAssetPath(back), 'mine/screenshots/menu-0a1b2c.JPG');
    expect(standardNoteKinds, contains('screenshot'));
    expect(screenshotsOnDay(index, '2026-10-04'), [shot]);
    expect(isSyncableVaultPath(shot.path), isTrue);
    expect(isSyncableVaultPath('_system/screenshots/status.json'), isTrue);
    expect(isSyncableVaultPath('_system/screenshots/run-request.json'), isTrue);
  });
  test('day screenshots sort by captured time with missing dates last', () {
    final early = NoteRef(
      id: 'early',
      path: 'early',
      title: 'Early',
      kind: 'screenshot',
      date: shot.date,
      outgoingLinks: const [],
      properties: const {'captured_at': '2026-10-04T08:00:00'},
    );
    final missing = NoteRef(
      id: 'missing',
      path: 'missing',
      title: 'Missing',
      kind: 'screenshot',
      date: shot.date,
      outgoingLinks: const [],
      properties: const {'captured_at': 'invalid'},
    );
    final ordered = screenshotsOnDay(
      VaultIndex(
        notesByPath: {
          missing.path: missing,
          shot.path: shot,
          early.path: early,
        },
        backlinksByTarget: const {},
        tasks: const [],
      ),
      shot.date!,
    );
    expect(ordered, [early, shot, missing]);
  });
  test('launchd watch and schedule arguments, XML escaping, validation', () {
    final watch = screenshotLaunchAgentPlist(
      home: '/Users/A&B',
      vault: '/vault <one>',
      mode: 'watch',
    );
    expect(watch, contains('/opt/homebrew/bin/uv'));
    expect(watch, contains('A&amp;B/Nextcloud/InstantUpload/Screenshots'));
    expect(
      watch,
      contains('<string>ollama_ocr.py</string><string>--watch</string>'),
    );
    expect(watch, contains('<key>KeepAlive</key><true/>'));
    expect(watch, isNot(contains('StartCalendarInterval')));
    final scheduled = screenshotLaunchAgentPlist(
      home: '/Users/me',
      vault: '/vault <one>',
      mode: 'schedule',
      time: '22:17',
    );
    expect(
      scheduled,
      contains(
        '<string>backfill.py</string><string>--vault</string><string>/vault &lt;one&gt;</string>',
      ),
    );
    expect(scheduled, contains('<key>Hour</key><integer>22</integer>'));
    expect(scheduled, contains('<key>Minute</key><integer>17</integer>'));
    expect(scheduled, isNot(contains('KeepAlive')));
    expect(
      () => screenshotLaunchAgentPlist(
        home: '/u',
        vault: '/v',
        mode: 'schedule',
        time: '24:60',
      ),
      throwsArgumentError,
    );
    expect(
      () =>
          screenshotLaunchAgentPlist(home: '/u', vault: '/v', mode: 'invalid'),
      throwsArgumentError,
    );
  });
  test(
    'registry persists and loads OCR mode and schedule with PDF settings',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'screenshots-settings-',
      );
      addTearDown(() => deleteTempDir(dir));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            ),
      );
      final registry = VaultRegistry(File('${dir.path}/vaults.json'), [
        VaultEntry(id: 'vault', name: 'Vault', path: dir.path),
      ], 'vault');
      await registry.setPdfPaper('a5');
      await registry.setScreenshotsOcr('schedule', '19:45');
      await registry.setScreenshotsFolder('/x/Shots');
      final loaded = await VaultRegistry.load();
      expect(loaded.screenshotsFolder, '/x/Shots');
      // Nothing is on before this device was asked.
      expect(loaded.sendScreenshots, isNull);
      expect(loaded.screenshotScripts, isNull);
      final from = DateTime.utc(2026, 12, 25);
      await loaded.setSendScreenshots(true, from: from);
      await loaded.allowScreenshotScripts('hash');
      final again = await VaultRegistry.load();
      expect(again.sendScreenshots, isTrue);
      expect(again.sendScreenshotsFrom, from);
      expect(again.screenshotScripts, 'hash');
      expect(loaded.screenshotsMode, 'schedule');
      expect(loaded.screenshotsTime, '19:45');
      expect(loaded.pdfPaper, 'a5');
    },
  );
  testWidgets(
    'day strip reads assets and opens screenshot without daily writes',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('screenshots-day-'),
      ))!;
      addTearDown(() => tester.runAsync(() => dir.delete(recursive: true)));
      final daily = File('${dir.path}/daily.typ');
      await tester.runAsync(() => daily.writeAsString('unchanged daily'));
      final opened = <String>[];
      final reads = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScreenshotStrip(
              index: index,
              day: '2026-10-04',
              onOpenPath: opened.add,
              imageResolver: (path) async {
                reads.add(path);
                return null;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Screenshots (1)'), findsOneWidget);
      expect(find.text('09:07'), findsOneWidget);
      expect(find.text('Kept screen'), findsNothing);
      await tester.tap(find.text('Saved screen'));
      expect(opened, [shot.path]);
      expect(reads, contains(screenshotAssetPath(shot)));
      expect(await tester.runAsync(daily.readAsString), 'unchanged daily');
    },
  );
  testWidgets('calendar marks screenshot days without a daily or backlink', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 350,
            child: MonthCalendar(
              dayMarks: (daily: <String>{}, refs: <String>{}),
              screenshotDays: const {'2026-10-04'},
              initialMonth: DateTime(2026, 10),
              onOpenDay: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const Key('screenshot-marker-2026-10-04')),
      findsOneWidget,
    );
  });
  testWidgets('screenshot shelf groups, filters, searches and updates triage', (
    tester,
  ) async {
    final statuses = <String>[];
    final ratings = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryView(
            searchOpen: true,
            index: index,
            calendar: const [],
            dayMarks: (daily: <String>{}, refs: <String>{}),
            progressByPath: const {},
            onOpenPath: (_) {},
            onOpenDay: (_) {},
            onSetTaskStatus: (_, _) async {},
            onSetReadStatus: (n, s) async => statuses.add('${n.id}:$s'),
            onSetRelevance: (n, r) async => ratings.add('${n.id}:$r'),
            onCreateNote: (_) {},
            onCreateEntity: () {},
            onImportMarkdownArticles: () async {},
            onReadPath: (_) {},
            onDeleteArticle: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Screenshots')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('list-display')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Group by: None'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group by: None'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('App').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('App').last);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.text('All · 2'), findsOneWidget);
    expect(find.text('Browser · 1'), findsOneWidget);
    expect(find.text('Editor · 1'), findsOneWidget);
    expect(find.text('Inbox · 1'), findsOneWidget);
    expect(find.text('Article'), findsNothing);
    expect(find.text('Import Markdown articles'), findsNothing);
    expect(find.byType(ScreenshotThumbnail), findsWidgets);
    await tester.tap(find.text('Inbox · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Kept screen'), findsNothing);
    await tester.longPress(find.text('Saved screen'));
    await tester.pumpAndSettle();
    final acted = find.widgetWithText(ListTile, 'Acted');
    await tester.ensureVisible(acted);
    await tester.pumpAndSettle();
    await tester.tap(acted);
    await tester.pumpAndSettle();
    expect(statuses, ['${shot.id}:acted']);
    await tester.tap(find.byTooltip('Screenshot actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('High').last);
    await tester.pumpAndSettle();
    expect(ratings, ['${shot.id}:high']);
    await tester.tap(find.byKey(const Key('list-display')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Group by: App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group by: App'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Month').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Month').last);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.text('October 2026 · 1'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('screenshots-search')),
      'flutter',
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved screen'), findsOneWidget);
  });
  testWidgets('screenshot categories group, filter and decorate cards', (
    tester,
  ) async {
    final notes = [
      shot.copyWith(
        tags: const ['music-concert'],
        properties: {...shot.properties, 'category': ' Food-Restaurant '},
      ),
      kept.copyWith(tags: const ['unrelated', 'music-concert']),
      const NoteRef(
        id: 'tag-fallback',
        path: 'screenshots/tag-fallback.typ',
        title: 'Tag fallback',
        kind: 'screenshot',
        outgoingLinks: [],
        tags: ['unrelated', 'music-concert'],
        properties: {'category': ' ', 'status': 'inbox'},
      ),
      const NoteRef(
        id: 'uncategorized',
        path: 'screenshots/uncategorized.typ',
        title: 'No category',
        kind: 'screenshot',
        outgoingLinks: [],
        tags: ['unrelated'],
        properties: {'category': 123},
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryView(
            searchOpen: true,
            initialTab: Surface.libraryScreenshots,
            index: VaultIndex(
              notesByPath: {for (final note in notes) note.path: note},
              backlinksByTarget: const {},
            ),
            calendar: const [],
            dayMarks: (daily: <String>{}, refs: <String>{}),
            progressByPath: const {},
            onOpenPath: (_) {},
            onOpenDay: (_) {},
            onSetTaskStatus: (_, _) async {},
            onSetReadStatus: (_, _) async {},
            onSetRelevance: (_, _) async {},
            onCreateNote: (_) {},
            onCreateEntity: () {},
            onImportMarkdownArticles: () async {},
            onReadPath: (_) {},
            onDeleteArticle: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('list-display')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Group by: None'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group by: None'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Category').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Category').last);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.text('music-concert · 2'), findsNWidgets(2));
    expect(find.text('food-restaurant · 1'), findsNWidgets(2));
    expect(find.text('No value · 1'), findsOneWidget);
    final card = find.byKey(ValueKey(shot.path));
    final icon = find.descendant(
      of: card,
      matching: find.byIcon(Icons.restaurant),
    );
    expect(icon, findsOneWidget);
    expect(tester.widget<Icon>(icon).semanticLabel, 'food-restaurant');
    expect(tester.widget<Icon>(icon).size, 14);
    final time = find.descendant(
      of: card,
      matching: find.text('09:07 · Browser'),
    );
    expect(tester.getRect(icon).right, lessThan(tester.getRect(time).left));
    expect(find.byIcon(Icons.music_note), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byKey(ValueKey(notes.last.path)),
        matching: find.byIcon(Icons.category),
      ),
      findsNothing,
    );
    final chip = find.byKey(const Key('quick-chip-category=music-concert'));
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(shot.path)), findsNothing);
    expect(find.byKey(ValueKey(kept.path)), findsOneWidget);
    expect(find.text('No value · 1'), findsNothing);
    final inbox = find.widgetWithText(ChoiceChip, 'Inbox · 3');
    await tester.ensureVisible(inbox);
    await tester.tap(inbox);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(kept.path)), findsNothing);
    expect(find.text('Tag fallback'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('screenshots-search')),
      'missing',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(kept.path)), findsNothing);
    expect(find.text('Nothing matches'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('screenshots-search')), '');
    await tester.pumpAndSettle();
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    // Choosing another chip replaced this one: choose it, then take it off.
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(
            find.descendant(of: chip, matching: find.byType(ChoiceChip)),
          )
          .selected,
      isFalse,
    );
    expect(find.byKey(ValueKey(shot.path)), findsOneWidget);
    expect(find.text('No value · 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final width in [360.0, 1200.0]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('screenshot grid at width $width and text scale $scale', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 1000);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final notes = List.generate(
          14,
          (i) => NoteRef(
            id: 'grid-$i',
            path: 'screenshots/grid-${i + 10}.typ',
            title: 'A long screenshot title that wraps onto two lines $i',
            kind: 'screenshot',
            date: shot.date,
            outgoingLinks: const [],
            properties: {...shot.properties, 'category': 'fashion-bags'},
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              platform: width == 1200
                  ? TargetPlatform.macOS
                  : TargetPlatform.android,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: WorkSurface(
                child: LibraryView(
                  initialTab: Surface.libraryScreenshots,
                  index: VaultIndex(
                    notesByPath: {for (final note in notes) note.path: note},
                    backlinksByTarget: const {},
                  ),
                  calendar: const [],
                  dayMarks: (daily: <String>{}, refs: <String>{}),
                  progressByPath: const {},
                  onOpenPath: (_) {},
                  onOpenDay: (_) {},
                  onSetTaskStatus: (_, _) async {},
                  onSetReadStatus: (_, _) async {},
                  onSetRelevance: (_, _) async {},
                  onCreateNote: (_) {},
                  onCreateEntity: () {},
                  onImportMarkdownArticles: () async {},
                  onReadPath: (_) {},
                  onDeleteArticle: (_) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(Card), findsWidgets);
        expect(find.byType(ListTile), findsNothing);
        final first = find.byKey(ValueKey(notes.first.path));
        final second = find.byKey(ValueKey(notes[1].path));
        final tile = tester.getRect(first);
        expect(tile.height, closeTo(tile.width, 0.01));
        final titleFinder = find.descendant(
          of: first,
          matching: find.text(notes.first.title),
        );
        expect(tester.widget<Text>(titleFinder).maxLines, 2);
        final titleRect = tester.getRect(titleFinder);
        expect(titleRect.left, greaterThanOrEqualTo(tile.left));
        expect(titleRect.top, greaterThanOrEqualTo(tile.top));
        expect(titleRect.right, lessThanOrEqualTo(tile.right));
        expect(titleRect.bottom, lessThanOrEqualTo(tile.bottom));
        final metadata = find.descendant(
          of: first,
          matching: find.text('09:07 · Browser'),
        );
        expect(
          tester.getRect(metadata).top,
          greaterThanOrEqualTo(titleRect.bottom),
        );
        expect(tester.getRect(metadata).bottom, lessThanOrEqualTo(tile.bottom));
        final thumbnail = tester.getSize(
          find.descendant(
            of: first,
            matching: find.byType(ScreenshotThumbnail),
          ),
        );
        expect(thumbnail.height, closeTo(tile.width, 0.01));
        expect(thumbnail.width, closeTo(tile.width, 0.01));
        expect(tester.getRect(second).top, tile.top);
        final columns = ((width - 40) / 188).ceil();
        expect(columns, width == 360 ? 2 : greaterThan(2));
        final nextRow = tester.getRect(
          find.byKey(ValueKey(notes[columns].path)),
        );
        expect(nextRow.top - tile.bottom, closeTo(8, 0.01));
      });
    }
  }
  testWidgets('phone OCR controls are read-only but Process now works', (
    tester,
  ) async {
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenshotsSettings(
            mode: 'both',
            time: '03:00',
            editable: false,
            onConfigure: (_, _) async =>
                fail('Phone must not configure launchd'),
            onProcessNow: () async {
              requests++;
            },
            readStatus: () async => jsonEncode({
              'last_run': '2026-10-04',
              'processed': 12,
              'errors': 2,
            }),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<String>), findsNWidgets(3));
    expect(
      tester
          .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
          .groupValue,
      'watch',
    );
    for (final radio in tester.widgetList<RadioListTile<String>>(
      find.byType(RadioListTile<String>),
    )) {
      expect(radio.enabled, isFalse);
    }
    expect(find.textContaining('12 processed'), findsOneWidget);
    await tester.tap(find.text('Process now'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Mac mode callback persists selected schedule and reports missing status',
    (tester) async {
      final configured = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScreenshotsSettings(
              mode: 'off',
              time: '03:00',
              editable: true,
              onConfigure: (m, t) async => configured.add('$m:$t'),
              onProcessNow: () async {},
              readStatus: () async => throw const FormatException('missing'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No screenshot status available'), findsOneWidget);
      await tester.tap(find.text('On schedule'));
      await tester.pumpAndSettle();
      expect(configured, ['schedule:03:00']);
      expect(find.text('Every day at 03:00'), findsOneWidget);
      await tester.tap(find.text('Right after it is added'));
      await tester.pumpAndSettle();
      expect(configured, ['schedule:03:00', 'both:03:00']);
      expect(find.text('Every day at 03:00'), findsNothing);
      await tester.tap(find.text('Only when I ask'));
      await tester.pumpAndSettle();
      expect(configured, ['schedule:03:00', 'both:03:00', 'off:03:00']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a phone shows and changes the mode the Mac runs', (
    tester,
  ) async {
    final configured = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenshotsSettings(
            mode: 'off',
            time: '03:00',
            editable: true,
            readWanted: () async => ('schedule', '04:15'),
            onConfigure: (m, t) async => configured.add('$m:$t'),
            onProcessNow: () async {},
            readStatus: () async => throw const FormatException('missing'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Every day at 04:15'), findsOneWidget);
    await tester.tap(find.text('Right after it is added'));
    await tester.pumpAndSettle();
    expect(configured, ['both:04:15']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a Mac running both shows "Right after it is added"', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenshotsSettings(
            mode: 'both',
            time: '03:00',
            editable: true,
            onConfigure: (_, _) async {},
            onProcessNow: () async {},
            readStatus: () async => '{}',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Every day at 03:00'), findsNothing);
    expect(
      tester
          .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
          .groupValue,
      'watch',
    );
    await tester.pumpWidget(const SizedBox());
  });
}

void monthCalendarCurrentDayTests() {
  testWidgets('the open day is outlined, today is not', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 350,
            child: MonthCalendar(
              dayMarks: (daily: <String>{}, refs: <String>{}),
              initialMonth: DateTime(2026, 10),
              currentDay: DateTime(2026, 10, 14),
              onOpenDay: (_) {},
            ),
          ),
        ),
      ),
    );
    bool outlined(String iso) => tester
        .widgetList<Container>(
          find.descendant(
            of: find.byKey(Key('calendar-day-$iso')),
            matching: find.byType(Container),
          ),
        )
        .any(
          (c) =>
              c.decoration is BoxDecoration &&
              (c.decoration! as BoxDecoration).border != null,
        );
    expect(outlined('2026-10-14'), isTrue);
    expect(outlined('2026-10-15'), isFalse);
  });
}
