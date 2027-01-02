import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_openlabtwin/anthorum_openlabtwin.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';
import 'package:anthorum/workspace_controller.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';

void main() {
  SettingsSheet sheet({
    Map<String, dynamic> calendars = const {},
    Future<void> Function(Map<String, dynamic>)? onConfigure,
    Future<void> Function()? onExport,
    WorkspaceController? workspace,
  }) => SettingsSheet(
    workspace: workspace,
    entries: settingsSearchEntries,
    onExportCalendar: onExport,
    calendarSettings: () => calendars,
    onConfigureCalendars: onConfigure,
    vaultPath: '/vault',
    syncStatusSubtitle: 'Offline',
    themeMode: ThemeMode.system,
    onThemeModeChanged: (_) {},
    onManageVaults: () {},
    onEnableReminders: () async {},
    onMigrateEntityTypes: () async {},
    onImportVault: () async {},
    onInstallModule: () async {},
  );

  testWidgets('own calendar is saved as a file from Calendars', (tester) async {
    var saved = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: sheet(onExport: () async => saved++)),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save events and tasks as a file'));
    await tester.pumpAndSettle();
    expect(saved, 1);
  });

  testWidgets('Other ICS calendar can be added and rejects http', (
    tester,
  ) async {
    Map<String, dynamic>? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(onConfigure: (value) async => saved = value),
        ),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add calendar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other (ICS link)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'Other');
    await tester.enterText(
      find.byType(TextField).at(1),
      'http://example.org/calendar.ics',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    await tester.enterText(
      find.byType(TextField).at(1),
      'https://example.org/calendar.ics',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(saved?['feeds'], hasLength(1));
    expect(saved?['feeds'].single['kind'], 'ics');
  });

  testWidgets('Calendars opened again shows what was added', (tester) async {
    final calendars = <String, dynamic>{'feeds': <Object?>[]};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(
            calendars: calendars,
            onConfigure: (value) async => calendars.addAll(value),
          ),
        ),
      ),
    );
    Future<void> add(String name) async {
      await tester.tap(find.text('Calendars'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Other (ICS link)'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), name);
      await tester.enterText(
        find.byType(TextField).at(1),
        'https://example.org/$name.ics',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    }

    await add('One');
    await add('Two');
    expect(
      [for (final feed in calendars['feeds'] as List) feed['name']],
      ['One', 'Two'],
    );
  });

  testWidgets('a calendar change is saved without Done', (tester) async {
    final saved = <List<Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(
            calendars: {
              'feeds': [
                {'id': 'one', 'kind': 'ics', 'name': 'One', 'url': ''},
              ],
            },
            onConfigure: (value) async =>
                saved.add([for (final feed in value['feeds']) feed['name']]),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    expect(find.text('Off: it has no link. Tap to add one.'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove calendar'));
    await tester.pumpAndSettle();
    expect(saved, [isEmpty]);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(saved.last, ['One']);

    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'Two');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Paste the link. It starts with https://'), findsOne);
    expect(saved, hasLength(2));
    await tester.enterText(
      find.byType(TextField).at(1),
      'https://example.org/two.ics',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved.last, ['Two']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(saved, hasLength(3));
  });

  testWidgets('a removed calendar comes back after the page is closed', (
    tester,
  ) async {
    final calendars = <String, dynamic>{
      'feeds': [
        {'id': 'one', 'kind': 'ics', 'name': 'One', 'url': ''},
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(
            calendars: calendars,
            onConfigure: (value) async => calendars.addAll(value),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove calendar'));
    await tester.pumpAndSettle();
    expect(calendars['feeds'], isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((calendars['feeds'] as List).single['name'], 'One');
  });

  testWidgets('a removed calendar does not come back into another box', (
    tester,
  ) async {
    final calendars = <String, dynamic>{
      'feeds': [
        {
          'id': 'one',
          'kind': 'ics',
          'name': 'One',
          'url': 'https://example.org/secret.ics',
        },
      ],
    };
    final workspace = StillWorkspace(MemoryVault());
    addTearDown(workspace.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(
            workspace: workspace,
            calendars: calendars,
            onConfigure: (value) async => calendars.addAll(value),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove calendar'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    workspace.vault = Vault.withStorage(MemoryVault());
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(calendars['feeds'], isEmpty);
    expect(find.textContaining('another box was opened'), findsOneWidget);
  });

  testWidgets('a calendar of another device shows on the open page', (
    tester,
  ) async {
    Map<String, Object?> feed(String id) => {
      'id': id,
      'kind': 'ics',
      'name': id,
      'url': '',
    };
    final calendars = <String, dynamic>{
      'feeds': [feed('one')],
    };
    Map<String, dynamic>? saved;
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    );
    addTearDown(workspace.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(
            workspace: workspace,
            calendars: calendars,
            onConfigure: (value) async => calendars.addAll(saved = value),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    calendars['feeds'] = [feed('two'), feed('one')];
    workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('two'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove calendar').last);
    await tester.pumpAndSettle();
    expect(saved!['before'], [feed('two'), feed('one')]);
    expect(saved!['feeds'], [feed('two')]);
  });

  testWidgets('a removed calendar comes back on the page opened again', (
    tester,
  ) async {
    final calendars = <String, dynamic>{
      'feeds': [
        {'id': 'one', 'kind': 'ics', 'name': 'One', 'url': ''},
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(
            calendars: calendars,
            onConfigure: (value) async => calendars.addAll(value),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove calendar'));
    await tester.pumpAndSettle();
    expect(calendars['feeds'], isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('One'), findsOneWidget);
    expect((calendars['feeds'] as List).single['name'], 'One');
  });

  testWidgets('IADE preset adds classes and lab feeds', (tester) async {
    Map<String, dynamic>? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: sheet(onConfigure: (value) async => saved = value),
        ),
      ),
    );
    await tester.tap(find.text('Calendars'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Google Calendar'), findsOneWidget);
    expect(find.text('IADE'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    activeExtensions = const [OpenLabTwinExtension()];
    addTearDown(() => activeExtensions = const []);
    await tester.tap(find.text('Add calendar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('IADE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    // Without a group it would be every class of the school.
    expect(find.text('Type a group, a programme or a degree'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Group'), 'A1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(saved?['feeds'], hasLength(2));
    expect(
      saved?['feeds'].map((feed) => feed['kind']),
      containsAll(['iade-timetable', 'ics']),
    );
  });

  testWidgets('Settings home has six groups and refreshes its summary', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: MaterialApp(
          home: SettingsSheet(
            entries: settingsSearchEntries,
            vaultPath: '/vault',
            syncStatusSubtitle: 'Offline',
            themeMode: ThemeMode.system,
            onThemeModeChanged: (_) {},
            onManageVaults: () {},
            onEnableReminders: () async {},
            onMigrateEntityTypes: () async {},
            onImportVault: () async {},
            onInstallModule: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.title as Text).data),
      [
        'General',
        'Calendars',
        'AI',
        'Sync',
        'Extensions',
        'Maintenance',
        'About',
      ],
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('General'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Letter').last);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Auto · Letter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
