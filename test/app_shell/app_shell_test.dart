import 'dart:async';
import 'dart:io';
// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/vault.dart';
import 'package:typst_flutter/typst_flutter.dart';
import '../support/main_places.dart';
import '../support/memory_vault.dart';
import '../support/notifications.dart';
import '../support/settle.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('test startup suppresses default database and updater work', (
    tester,
  ) async {
    final http = _StartupHttp();
    final previous = HttpOverrides.current;
    HttpOverrides.global = http;
    addTearDown(() => HttpOverrides.global = previous);
    final calls = <MethodCall>[];
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (call) async {
      calls.add(call);
      throw PlatformException(code: 'unexpected-startup-io');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    expect(await home.database, isNull);
    expect(calls, isEmpty);
    expect(http.calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final asset = await tester.runAsync(
      () => rootBundle
          .loadString('pubspec.yaml')
          .timeout(const Duration(seconds: 2)),
    );
    expect(asset, contains('name: anthorum'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'start-up shows Opening your notes, not Open pages, until they are open',
    (tester) async {
      final opening = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(startup: () => opening.future)),
      );
      await tester.pump();
      expect(find.text('No pages are open'), findsNothing);
      expect(find.text('Opening your pages...'), findsOneWidget);
      // Library before the vault is found: loading, not an empty vault.
      await tester.tap(find.text('Library').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Nothing here yet'), findsNothing);
      await tester.tap(find.text('Journal').last);
      await tester.pump(const Duration(milliseconds: 500));
      opening.complete();
      await tester.pumpAndSettle();
      expect(find.text('Opening your pages...'), findsNothing);
      expect(find.text('No pages are open'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('cancelled vault setup offers Open pages instead of an editor', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.close('Choose a vault folder to continue');
    await tester.pumpAndSettle();
    expect(find.byType(AnthorumRichEditor), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('No pages are open'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Open pages'))
          .onPressed,
      isNotNull,
    );
    home.workspace.vault = Vault.withStorage(MemoryVault());
    home.workspace.index = const VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
    );
    home.workspace.replaceNote('notes/a.typ', 'Writable note');
    await tester.pumpAndSettle();
    expect(find.byType(AnthorumRichEditor), findsOneWidget);
    expect(find.text('Open pages'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (state, composingOnly) in [
    (null, false),
    (AppLifecycleState.inactive, false),
    (AppLifecycleState.hidden, false),
    (AppLifecycleState.paused, false),
    (AppLifecycleState.inactive, true),
    (AppLifecycleState.hidden, true),
    (AppLifecycleState.paused, true),
  ]) {
    testWidgets(
      '${state?.name ?? 'sync trigger'} saves rich text before gated WebDAV completes; composingOnly=$composingOnly',
      (tester) async {
        final (storage, home) = await mountTaskTimers(tester);
        late GatedProxyHttp http;
        await tester.runAsync(() async {
          http = GatedProxyHttp();
        });
        final delays = NextcloudSync.busyRetryDelays;
        NextcloudSync.busyRetryDelays = const [Duration.zero];
        addTearDown(() => NextcloudSync.busyRetryDelays = delays);
        home.workspace.cloud = const NextcloudConfig(
          serverUrl: 'https://unused.invalid/Vault',
          username: 'alice',
          password: 'secret',
        );
        await tester.runAsync(
          () => HttpOverrides.runZoned(() async {
            final sync =
                home.workspace.syncNow(trigger: 'background') as Future<bool>;
            await Future.any([
              http.started.future,
              sync.then(
                (_) => throw StateError(
                  'Sync ended before request: ${home.workspace.status}',
                ),
              ),
            ]).timeout(
              const Duration(seconds: 2),
              onTimeout: () => throw StateError(
                'Before request: ${home.workspace.status} / ${home.workspace.syncStage}',
              ),
            );
            final first = '${home.richController.text}x';
            home.richController.value = TextEditingValue(
              text: first,
              selection: TextSelection.collapsed(offset: first.length),
              composing: composingOnly
                  ? TextRange(start: first.length - 1, end: first.length)
                  : TextRange.empty,
            );
            final text = '${first}y';
            home.richController.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
              composing: state == null
                  ? TextRange.empty
                  : TextRange(start: first.length - 1, end: text.length),
            );
            expect(home.dirty, isTrue);
            expect(home.workspace.dirty, !composingOnly);
            if (state == null) {
              await home.workspace.syncNow(trigger: 'background');
            } else {
              home.didChangeAppLifecycleState(state);
            }
            // Less than the autosave debounce; the lifecycle flush must land now.
            try {
              await Future<void>.delayed(const Duration(milliseconds: 50));
              expect(http.completed, 0);
              expect(await storage.readText('notes/a.typ'), contains('xy'));
            } finally {
              http.release.complete();
              await sync;
            }
          }, createHttpClient: (_) => http),
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('TyLog shell renders', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.system);
    expect(app.theme!.colorScheme.surface, const Color(0xFFF8FAFC));
    expect(app.theme!.colorScheme.onSurfaceVariant, const Color(0xFF3F414A));
    expect(app.theme!.hintColor, const Color(0xFF5F616A));
    expect(app.darkTheme!.brightness, Brightness.dark);
    expect(
      app.darkTheme!.scaffoldBackgroundColor,
      app.darkTheme!.colorScheme.surface,
    );
    // AppBar leads with the note title (a human-readable date once a daily
    // note is open) instead of an app title. No vault opens in tests, so the
    // fallback title shows here.
    expect(find.text('TyLog'), findsNothing);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Journal')),
      findsOneWidget,
    );
    expect(find.text('Save'), findsNothing);
    expect(find.byTooltip('Save'), findsNothing);
    expect(find.byTooltip('Graph'), findsNothing);
    // Search is a main place, so the top bar has no icon for it.
    expect(find.text('Search'), findsOneWidget);
    expect(mainPlace('Search'), findsOneWidget);
    expect(find.byKey(const Key('page-header-search')), findsNothing);
    expect(find.byTooltip('Read or edit'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.byType(Drawer), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(const Key('quick-capture')), findsNothing);
    expect(find.byTooltip('Quick actions'), findsNothing);
    // While start-up is still opening the vault there is no editor and no
    // "Choose vault" (it flashed on every start, persona explorer 2026-12-16).
    expect(find.byKey(const Key('rich-journal-editor')), findsNothing);
    expect(find.text('Open pages'), findsNothing);
    expect(find.text('Opening your pages...'), findsOneWidget);
  });

  testWidgets('graph mode switches reuse cached graphs for the same revision', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    final index = VaultIndex(
      notesByPath: {
        'notes/a.typ': const NoteRef(
          id: 'a',
          path: 'notes/a.typ',
          title: 'A',
          outgoingLinks: [],
        ),
        'notes/b.typ': const NoteRef(
          id: 'b',
          path: 'notes/b.typ',
          title: 'B',
          outgoingLinks: [],
          tags: ['shared'],
        ),
      },
      backlinksByTarget: const {},
    );
    controller
      ..vault = Vault.withStorage(MemoryVault())
      ..index = index
      ..note = 'notes/a.typ'
      ..indexRevision = 1;
    home.mode = 'graph';
    controller.notifyListeners();
    await tester.pump();

    final menu = tester.widget<PopupMenuButton<String>>(
      find.ancestor(
        of: find.byTooltip('Graph view'),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    final first = tester.widget<GraphView>(find.byType(GraphView)).graph;
    menu.onSelected!('allFiles');
    await tester.pump();
    menu.onSelected!('local');
    await tester.pump();

    expect(
      identical(first, tester.widget<GraphView>(find.byType(GraphView)).graph),
      isTrue,
    );
  });

  testWidgets('settings menu shows real app data', (tester) async {
    final version = (await tester.runAsync(appVersion))!;
    // Tall enough that every settings section is built (the list is lazy).
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byType(NavigationDestination).last);
    await tester.pumpAndSettle();
    // Settings is the last item in the More sheet, right after Vaults.
    final settings = find.widgetWithText(ListTile, 'Settings');
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(
      tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.title as Text).data),
      // AI shows only with the AI helpers extension on (CX.3).
      ['General', 'Calendars', 'Sync', 'Extensions', 'Maintenance', 'About'],
    );

    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    expect(find.text('Kept on this phone'), findsOneWidget);
    expect(find.text('Sync'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Maintenance'));
    await tester.pumpAndSettle();
    expect(find.text('Import vault'), findsOneWidget);
    for (final title in [
      'Problems',
      'Repairs',
      'What Anthorum learned',
      'Duplicates',
      'Clean up imported pages',
    ]) {
      expect(find.text(title), findsNothing, reason: title);
    }
    // A new vault has no tools for developers (FZ.6).
    for (final title in [
      'Latest health report',
      'Disk space',
      'Rebuild index',
      'Relink vault',
      'Update old kinds',
    ]) {
      expect(find.text(title), findsNothing);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(find.text('App version'), findsOneWidget);
    await settleUntil(tester, () => find.text(version).evaluate().isNotEmpty);
    expect(find.text(version), findsOneWidget);
    // The settings home asks `gh` for a token under a 5 s timeout; end that
    // timer on the fake clock instead of hoping the process already answered.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Split is in the view popup and its icon follows the mode', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await openEditorVault(tester);
    await tester.tap(find.byTooltip('Read or edit'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(PopupMenuItem<String>, 'Split'), findsOneWidget);
    await tester.tap(find.text('Split'));
    await tester.pumpAndSettle();
    final home = tester.state(find.byType(HomeScreen)) as dynamic;
    expect(home.mode, 'split');
    expect(
      find.descendant(
        of: find.byTooltip('Read or edit'),
        matching: find.byIcon(Icons.vertical_split),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('view chooser opens read preview source and editor modes', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await openEditorVault(tester);
    expect(find.byTooltip('Read or edit'), findsOneWidget);
    await tester.tap(find.byTooltip('Read or edit'));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(5));
    for (final icon in [
      AppIcons.edit,
      Icons.chrome_reader_mode_outlined,
      Icons.preview_outlined,
      Icons.code,
      Icons.vertical_split,
    ]) {
      expect(
        find.descendant(
          of: find.byType(PopupMenuItem<String>),
          matching: find.byIcon(icon),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    for (final item in tester.widgetList<PopupMenuItem<String>>(
      find.byType(PopupMenuItem<String>),
    )) {
      expect(item.height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.text('Read').last);
    await tester.pump();
    expect(find.byType(SelectionArea), findsWidgets);
    expect(find.byTooltip('Read or edit'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pump();

    await setViewMode(tester, 'Preview');

    final viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(
      double.parse(viewer.inputs!['tylog-page-width']!),
      closeTo(
        tester.getSize(find.byType(TypstDocumentViewer)).width /
            viewer.pixelsPerPt,
        0.1,
      ),
    );
    tester.view.physicalSize = const Size(1000, 600);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 401));
    final resized = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(
      double.parse(resized.inputs!['tylog-page-width']!),
      closeTo(
        tester.getSize(find.byType(TypstDocumentViewer)).width /
            resized.pixelsPerPt,
        0.1,
      ),
    );
    await setViewMode(tester, 'Source');

    expect(find.byType(TextField), findsOneWidget);
    await setViewMode(tester, 'Edit');

    expect(find.byKey(const Key('rich-journal-editor')), findsOneWidget);
  });

  testWidgets('reading mode reflows phone text and keeps only reader controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await openEditorVault(tester);
    await openSource(tester);
    await tester.enterText(
      find.byType(TextField),
      List.generate(
        80,
        (index) =>
            'Paragraph $index has enough words to wrap naturally on a phone screen.',
      ).join('\n\n'),
    );
    await setViewMode(tester, 'Read');
    await tester.pump();

    expect(find.widgetWithText(AppBar, 'Read'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byTooltip('Read or edit'), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.byTooltip('Reading settings'), findsOneWidget);
    expect(find.text('Schedule'), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('reading-document'))).width,
      lessThanOrEqualTo(324),
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('reading-progress')),
          )
          .value,
      closeTo(0, 0.01),
    );

    final scroll = tester
        .widget<SingleChildScrollView>(find.byKey(const Key('reading-scroll')))
        .controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent / 2);
    await tester.pump();
    final oldFraction = scroll.offset / scroll.position.maxScrollExtent;
    final oldFontSize = MediaQuery.textScalerOf(
      tester.element(find.byKey(const Key('reading-document'))),
    ).scale(16);

    await tester.tap(find.byTooltip('Reading settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reading-font-larger')));
    await tester.pump();
    await tester.pump();

    expect(find.text('110%'), findsOneWidget);
    expect(
      MediaQuery.textScalerOf(
        tester.element(find.byKey(const Key('reading-document'))),
      ).scale(16),
      greaterThan(oldFontSize),
    );
    expect(
      scroll.offset / scroll.position.maxScrollExtent,
      closeTo(oldFraction, 0.02),
    );

    await tester.tap(find.byKey(const Key('reading-night-mode')));
    await tester.pump();
    expect(
      Theme.of(
        tester.element(find.byKey(const Key('reading-document'))),
      ).brightness,
      Brightness.dark,
    );

    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('reading-progress')),
          )
          .value,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reading mode handles system back and fullscreen restoration', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await openEditorVault(tester);
    await setViewMode(tester, 'Read');
    await tester.tap(find.byTooltip('Reading settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reading-fullscreen')));
    await tester.pump();
    expect(
      calls,
      contains(
        isMethodCall(
          'SystemChrome.setEnabledSystemUIMode',
          arguments: 'SystemUiMode.immersiveSticky',
        ),
      ),
    );

    // The first Back closes the still-open Reading settings menu (AU.14),
    // the second leaves the reader.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(const Key('reading-fullscreen')), findsNothing);
    expect(find.byKey(const Key('rich-journal-editor')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(const Key('rich-journal-editor')), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(
      calls,
      contains(
        isMethodCall(
          'SystemChrome.setEnabledSystemUIMode',
          arguments: 'SystemUiMode.edgeToEdge',
        ),
      ),
    );
  });

  testWidgets('graph remains available from overflow', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    // Graph shows once pages link to each other.
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.index = const VaultIndex(
      notesByPath: {
        'notes/ana.typ': NoteRef(
          id: 'ana',
          path: 'notes/ana.typ',
          title: 'Ana',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: {
        'notes/ana.typ': ['notes/bo.typ'],
      },
    );
    home.workspace.notifyListeners();

    expect(find.byTooltip('Graph'), findsNothing);
    await tester.tap(find.byType(NavigationDestination).last);
    await tester.pumpAndSettle();
    expect(find.text('Graph'), findsOneWidget);
    expect(find.text('Sync'), findsNothing);
  });

  testWidgets('Articles starts with Markdown batch import', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    // Articles belong to the Research extension (CX.3).
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.enabledExtensions.value = {'research'};
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Library').last);
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    expect(find.text('Save link'), findsOneWidget);
    expect(find.text('Import Markdown articles'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('library-more')));
    await tester.pumpAndSettle();
    expect(find.text('Import Markdown articles'), findsOneWidget);
  });

  testWidgets('TyLog fits a phone-width screen', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}

class _StartupHttp extends HttpOverrides {
  int calls = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    calls++;
    throw StateError('test startup attempted HTTP');
  }
}
