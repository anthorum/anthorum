// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/bot_vault/decisions.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_core/anthorum_core.dart' show Mount;
import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/idea_hub.dart';
import 'package:anthorum/widgets/linked_references.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum/widgets/compact_date_title.dart';
import '../support/incoming_screen.dart';
import '../support/main_places.dart';
import '../support/notifications.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';
import 'support/mobile_home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  for (final destination in [2]) {
    testWidgets('system back from destination $destination returns to Today', (
      tester,
    ) async {
      final home = await mountToday(tester, const Size(400, 800));
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 0);
      expect(home.mode, 'normal');
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final tab in [
    'Pages',
    'Articles',
    'Screenshots',
    'Tasks',
    'Calendar',
    'Recordings',
  ]) {
    testWidgets('Library $tab system back returns to Today', (tester) async {
      final home = await mountToday(tester, const Size(480, 800));
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(1);
      await tester.pumpAndSettle();
      await selectLibraryTab(tester, tab);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 0);
      expect(home.mode, 'normal');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Today note editor system back returns to Today', (tester) async {
    final home = await mountToday(tester, const Size(400, 800));
    tester
        .widget<TodayPage>(find.byType(TodayPage))
        .onOpenPath('notes/current.typ');
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/current.typ');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.primaryDestination, 0);
    expect(find.byType(TodayPage), findsOneWidget);
    expect(home.workspace.note, isNot('notes/current.typ'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'daily dock counts incoming and references and hides while typing',
    (tester) async {
      final home = await mountToday(tester, const Size(360, 800));
      final editor = find.byType(AnthorumRichEditor);
      final before = tester.element(editor);
      final beforeBounds = tester.getRect(editor);
      final dayPath = home.workspace.note as String;
      const day = '2026-10-14';
      const linkedPath = 'notes/linked.typ';
      const shotPath = 'screenshots/shot-aaaaaaaaaaaaaaaa.typ';
      await home.workspace.vault.storage.writeText(
        linkedPath,
        'See #tylog.ref-note("2026-10-14")[this day]',
      );
      home.workspace.index = VaultIndex(
        notesByPath: {
          dayPath: NoteRef(
            id: day,
            path: dayPath,
            title: day,
            kind: 'daily',
            date: day,
            outgoingLinks: const [],
          ),
          linkedPath: const NoteRef(
            id: 'linked',
            path: linkedPath,
            title: 'Linked note',
            outgoingLinks: [day],
          ),
          shotPath: const NoteRef(
            id: 'shot-aaaaaaaaaaaaaaaa',
            path: shotPath,
            title: 'Daily screenshot',
            kind: 'screenshot',
            date: day,
            outgoingLinks: [],
          ),
          'audio/daily.typ': const NoteRef(
            id: 'daily-audio',
            path: 'audio/daily.typ',
            title: 'Daily audio',
            kind: 'audio',
            date: day,
            outgoingLinks: [],
          ),
        },
        backlinksByTarget: {
          dayPath: [linkedPath],
        },
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      final incoming = find.byKey(const ValueKey('today-dock-incoming'));
      final refs = find.byKey(const ValueKey('today-dock-refs'));
      expect(
        find.descendant(
          of: incoming,
          matching: find.text('2 questions in Incoming'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: refs, matching: find.text('1')),
        findsOneWidget,
      );
      expect(find.byType(ScreenshotStrip), findsNothing);
      expect(find.byType(LinkedReferences), findsNothing);
      expect(tester.element(editor), same(before));
      final bounds = tester.getRect(editor);
      expect(bounds.top, beforeBounds.top);
      expect(bounds.left, beforeBounds.left);
      expect(bounds.width, beforeBounds.width);
      expect(bounds.height, beforeBounds.height - 48);
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      expect(tester.getRect(editor), bounds);
      // It reads the questions from the disk, so its spinner never settles.
      await tapIncomingOfDay(tester);
      expect(find.byType(ScreenshotStrip), findsOneWidget);
      expect(find.text('Incoming (2)'), findsOneWidget);
      expect(find.text('Daily screenshot'), findsOneWidget);
      Navigator.of(tester.element(find.byType(ScreenshotStrip))).pop();
      await tester.pumpAndSettle();
      // The letters of a test are wide: the row scrolls to it.
      await tester.ensureVisible(refs);
      await tester.tap(refs);
      await tester.pumpAndSettle();
      expect(find.byType(LinkedReferences), findsOneWidget);
      expect(find.text('Linked note'), findsOneWidget);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('today-dock')), findsNothing);
      expect(tester.widget<TodayPage>(find.byType(TodayPage)).typing, isTrue);
      expect(tester.element(editor), same(before));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(incoming, findsOneWidget);
      expect(refs, findsOneWidget);
      expect(tester.element(editor), same(before));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets("an item answered on the bot's page is not asked in Incoming", (
    tester,
  ) async {
    final bot = Directory.systemTemp.createTempSync('bot');
    addTearDown(() => deleteTempDir(bot));
    const items = ['item-1', 'item-2'];
    File('${bot.path}/bot-vault.json').writeAsStringSync('{"schema":1}');
    Directory('${bot.path}/items').createSync();
    for (final item in items) {
      File('${bot.path}/items/$item.typ').writeAsStringSync('draft');
    }
    await tester.runAsync(
      () => BotVaultDecisions(bot).record(items.first, 'accepted'),
    );
    final home = await mountToday(tester, const Size(360, 800));
    home.workspace.mounts = [
      Mount.fromJson({
        'id': 'bot',
        'name': 'Bot',
        'source': {'kind': 'folder', 'path': bot.path, 'botVault': true},
        'push': false,
      }),
    ];
    home.workspace.index = VaultIndex(
      notesByPath: {
        for (final item in items)
          'ext/bot/items/$item.typ': NoteRef(
            id: 'news-$item',
            path: 'ext/bot/items/$item.typ',
            title: item,
            outgoingLinks: const [],
          ),
      },
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    final incoming = find.byKey(const ValueKey('today-dock-incoming'));
    await settleUntil(tester, () => incoming.evaluate().isNotEmpty);
    expect(
      find.descendant(
        of: incoming,
        matching: find.text('1 question in Incoming'),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('daily without incoming or backlinks has no dock chips', (
    tester,
  ) async {
    await mountToday(tester, const Size(360, 800));
    expect(find.byKey(const ValueKey('today-dock-incoming')), findsNothing);
    expect(find.byKey(const ValueKey('today-dock-refs')), findsNothing);
    expect(find.byType(ScreenshotStrip), findsNothing);
    expect(find.byType(LinkedReferences), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('daily Incoming dock remains available across navigation', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(360, 800));
    // Back from another tab opens the real today, not the fixture's day.
    final now = DateTime.now();
    final days = {
      RegExp(
        r'(\d{4}-\d{2}-\d{2})\.typ$',
      ).firstMatch(home.workspace.note!)![1]!,
      '${now.year}-${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}',
    };
    home.workspace.index = VaultIndex(
      notesByPath: {
        for (final day in days)
          'audio/$day.typ': NoteRef(
            id: 'daily-audio-$day',
            path: 'audio/$day.typ',
            title: 'Daily audio',
            kind: 'audio',
            date: day,
            outgoingLinks: const [],
          ),
      },
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final incoming = find.byKey(const ValueKey('today-dock-incoming'));
    expect(incoming, findsOneWidget);
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(incoming, findsOneWidget);
    expect(find.byType(ScreenshotStrip), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('swiping the date title steps the journal a day', (tester) async {
    final home = await mountToday(tester, const Size(360, 800));
    final start = home.workspace.note!;
    final day = RegExp(r'(\d{4})-(\d{2})-(\d{2})\.typ$').firstMatch(start)!;
    final next = DateTime(
      int.parse(day[1]!),
      int.parse(day[2]!),
      int.parse(day[3]!) + 1,
    );
    String path(DateTime d) =>
        'daily/${d.year}/${d.month.toString().padLeft(2, '0')}/'
        '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}.typ';
    await tester.fling(find.byType(JournalHeading), const Offset(-200, 0), 800);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(home.workspace.note, path(next));
    await tester.fling(
      find.byType(CompactDateTitle),
      const Offset(200, 0),
      800,
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(home.workspace.note, start);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the day title does not jump between Today and another day', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(360, 800));
    final title = find.byType(CompactDateTitle);
    final today = tester.getRect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Journal')),
    );
    expect(find.byTooltip('Previous day'), findsNothing);
    expect(find.byTooltip('Next day'), findsNothing);
    await prepareSearchResult(home);
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText ==
                'Search pages, tasks, and attachments',
      ),
      'пробежка',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sat, April 1, 2023'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
    expect(tester.getRect(title).left, closeTo(today.left, 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('landscape Today shows the dock', (tester) async {
    await mountToday(tester, const Size(780, 360));
    expect(find.byType(TodayPage), findsOneWidget);
    expect(find.byType(IdeaHubStrip), findsNothing);
    expect(find.byType(ScreenshotStrip), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('today-dock'))).height, 0);
    expect(find.byKey(const ValueKey('today-dock-agenda')), findsNothing);
    expect(find.byKey(const ValueKey('today-dock-incoming')), findsNothing);
    expect(find.byKey(const ValueKey('today-dock-refs')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a newer tab wins while Today waits for a dirty save', (
    tester,
  ) async {
    final storage = GatedStorage();
    final home = await mount(tester, storage);
    home.primaryDestination = 2;
    home.mode = 'library';
    dirty(home);
    home.workspace.notifyListeners();
    await tester.pump();
    final release = Completer<void>();
    storage.writeGate = release.future;
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(0);
    await tester.pump();
    expect(home.primaryDestination, 0);
    nav.onDestinationSelected!(1);
    await tester.pump();
    expect(home.primaryDestination, 2);
    expect(home.mode, 'library');
    release.complete();
    await tester.pumpAndSettle();
    expect(home.primaryDestination, 2);
    expect(home.mode, 'library');
    expect(home.workspace.note, 'notes/current.typ');
    expect(home.sourceController.text, 'Unsaved edit');
    await tester.pumpWidget(const SizedBox());
  });
}
