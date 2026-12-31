import 'dart:async';

import 'package:anthorum/widgets/find_actions.dart';
import 'package:anthorum_ui/surfaces.dart';
// ignore: depend_on_referenced_packages
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/journal_vault.dart';
import '../support/main_places.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _search(WidgetTester tester, String query) async {
  await tester.tap(mainPlace('Search'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, query);
  await tester.pumpAndSettle(const Duration(seconds: 1));
}

void main() {
  test('every entry of the app is found by its label', () {
    for (final surface in Surface.values) {
      expect(
        findActions(surface.label).map((f) => f.surface),
        contains(surface),
        reason: '${surface.name} is not found as "${surface.label}"',
      );
    }
  }, tags: 'extension');

  test('the words people use find the action or the setting', () {
    void leads(String query, Surface surface) => expect(
      findActions(query).take(3).map((f) => f.surface),
      contains(surface),
      reason: query,
    );
    leads('share', Surface.moreShare);
    leads('share', Surface.pageSharePdf);
    leads('share', Surface.shares);
    for (final word in ['trip', 'travel', 'send', 'invite']) {
      leads(word, Surface.moreShare);
    }
    leads('calendar', Surface.libraryCalendar);
    leads('dark', Surface.settingsGeneral);
    leads('night mode', Surface.settingsGeneral);
    leads('delete', Surface.pageDelete);
    leads('remove', Surface.libraryNotes);
    for (final word in ['pdf', 'book', 'e-book']) {
      leads(word, Surface.createBook);
    }
    leads('task', Surface.libraryTasks);
    leads('to do', Surface.libraryTasks);
    leads('help', Surface.moreHelp);
    leads('sync', Surface.settingsSync);
    leads('graph', Surface.moreGraph);
    expect(findActions('a'), isEmpty);
    expect(findActions('mortgage'), isEmpty);
  });

  testWidgets('Search shows three rows of what the app can do, then the rest', (
    tester,
  ) async {
    await openJournal(tester, days: {});
    await _search(tester, 'share');
    expect(find.text('Do'), findsOneWidget);
    expect(find.text('Share with someone'), findsOneWidget);
    expect(find.text('Share this page as PDF'), findsOneWidget);
    expect(find.text('About this vault › Send some pages'), findsOneWidget);
    expect(find.text('Share from another app'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('search-more-actions')));
    await tester.pumpAndSettle();
    expect(find.text('Share from another app'), findsOneWidget);
    await tester.tap(find.text('Share with someone'));
    await tester.pumpAndSettle();
    expect(find.text('Search pages, tasks, and attachments'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settings that fit have a heading of their own', (tester) async {
    await openJournal(tester, days: {});
    await _search(tester, 'sync');
    expect(find.text('Do'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Connect a second phone'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a result opens the place itself', (tester) async {
    final (home, _) = await openJournal(tester, days: {});
    await _search(tester, 'calendar');
    await tester.tap(find.widgetWithText(ListTile, 'Calendar').first);
    await tester.pumpAndSettle();
    expect(home.primaryDestination, 2);
    expect(find.text('Search pages, tasks, and attachments'), findsNothing);

    await _search(tester, 'dark');
    await tester.tap(find.text('Dark or light theme'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'General'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an entry that is off leads to the switch', (tester) async {
    await openJournal(tester, days: {});
    await _search(tester, 'flashcards');
    expect(find.text('Switch on Flashcards to use it'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'Flashcards'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Extensions'), findsOneWidget);
    expect(find.text('Switch on Flashcards to use it.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, tags: 'extension');

  testWidgets('Import highlights leads to its own switch', (tester) async {
    final (home, _) = await openJournal(tester, days: {});
    await _search(tester, 'import highlights');
    await tester.tap(find.widgetWithText(ListTile, 'Import highlights'));
    await tester.pumpAndSettle();
    expect(find.text('Switch on Book highlights to use it.'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('extensions-highlights-switch')),
    );
    await tester.pumpAndSettle();
    expect(home.workspace.shows(Surface.bookHighlights), isTrue);
    final picker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _NoFile();
    addTearDown(() => FilePickerPlatform.instance = picker);
    await tester.tap(
      find.byKey(const ValueKey('extensions-highlights-import')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('extensions-highlights-switch')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  }, tags: 'extension');

  testWidgets('More has Help, and its rows open the places', (tester) async {
    final (home, _) = await openJournal(tester, days: {});
    await tester.tap(mainPlace('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    expect(find.text('How do I…'), findsOneWidget);
    for (final (question, _) in howDoI) {
      expect(find.text(question), findsOneWidget);
    }
    expect(find.text('Learn it step by step'), findsOneWidget);
    await tester.tap(find.text('Find the calendar'));
    await tester.pumpAndSettle();
    expect(find.text('How do I…'), findsNothing);
    expect(home.primaryDestination, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Help table is searched', (tester) async {
    await openJournal(tester, days: {});
    await tester.tap(mainPlace('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('help-search')),
      'import vault',
    );
    await tester.pumpAndSettle();
    expect(find.text('Settings > Maintenance'), findsOneWidget);
    expect(find.text('How do I…'), findsNothing);
    await tester.tap(find.text('Import vault'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Maintenance'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('About has the same Help', (tester) async {
    await openJournal(tester, days: {});
    await _search(tester, 'about');
    await tester.tap(find.widgetWithText(ListTile, 'About').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Help'));
    await tester.pumpAndSettle();
    expect(find.text('How do I…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a search with nothing found leads to Help', (tester) async {
    await openJournal(tester, days: {});
    await _search(tester, 'zzzz');
    expect(find.text('No matches'), findsOneWidget);
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    expect(find.text('How do I…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Delete page from Search never takes a page out of sight', (
    tester,
  ) async {
    final (home, storage) = await openJournal(
      tester,
      days: {0: 'Keep this.\n'},
    );
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    await _search(tester, 'delete');
    await tester.tap(find.widgetWithText(ListTile, 'Delete page…'));
    await tester.pumpAndSettle();
    expect(find.text('Open a page first, then tap ⋮ at the top.'), findsOne);
    expect(find.byType(AlertDialog), findsNothing);
    expect(await storage.exists(dayPath(daysAgo(0))), isTrue);
    expect(home.primaryDestination, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every row of Search and Help opens without an error', (
    tester,
  ) async {
    final picker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _NoFile();
    addTearDown(() => FilePickerPlatform.instance = picker);
    final (home, _) = await openJournal(tester, days: {});
    for (final found in allFinds) {
      unawaited(home.openFindForTesting(found));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull, reason: found.title);
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .popUntil((route) => route.isFirst);
      await tester.pumpAndSettle(const Duration(seconds: 6));
    }
    await tester.pumpWidget(const SizedBox());
  });
}

/// A person who closes the file chooser.
class _NoFile extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => const [];
}
