import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Going through conflicts: nothing typed is lost, and "one by one" is.
void main() {
  testWidgets('closing asks before it drops an edited text', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<ConflictDecision>(
              context: context,
              builder: (_) => SyncConflictDialog(
                path: 'notes/a.typ',
                localText: 'one\nhere\n',
                remoteText: 'one\nthere\n',
                localBytes: 9,
                remoteBytes: 10,
                remoteExists: true,
                readsAsPage: (_) async => true,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('open'));
    await tap(find.text('Show the difference'));
    expect(
      find.text('Tap a row to switch which version is kept there.'),
      findsOneWidget,
    );
    await tap(find.text('Edit the text myself'));
    // Nothing typed yet: closes at once.
    await tap(find.byTooltip('Close'));
    expect(find.byType(SyncConflictDialog), findsNothing);

    await tap(find.text('open'));
    await tap(find.text('Show the difference'));
    await tap(find.text('Edit the text myself'));
    await tester.enterText(find.byType(TextField), 'my own words');
    await tap(find.byTooltip('Close'));
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tap(find.text('Keep editing'));
    expect(find.text('my own words'), findsOneWidget);
  });

  testWidgets('a joined text that could not be checked is not saved', (
    tester,
  ) async {
    ConflictDecision? decision;
    var checks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => decision = await showDialog(
              context: context,
              builder: (_) => SyncConflictDialog(
                path: 'notes/a.typ',
                localText: 'one\nhere\n',
                remoteText: 'one\nthere\n',
                localBytes: 9,
                remoteBytes: 10,
                remoteExists: true,
                readsAsPage: (_) async {
                  if (++checks == 1) throw StateError('no compiler');
                  return true;
                },
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show the difference'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep everything from both'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(decision, isNull);
    expect(find.textContaining("can't be joined safely"), findsNothing);
    expect(find.textContaining('could not be checked'), findsOneWidget);
    // The next try checks again.
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(checks, 2);
    expect(decision?.resolution, SyncConflictResolution.merge);
  });

  testWidgets('review one by one opens each until one is left open', (
    tester,
  ) async {
    SyncConflict conflict(String id) => SyncConflict(
      id: id,
      path: 'notes/$id.typ',
      recordPath: '.anthorum/conflicts/$id.json',
      createdAt: DateTime.utc(2026, 8, 7),
      localExists: true,
      remoteExists: true,
      localSnapshot: '.anthorum/conflicts/$id.local',
      remoteSnapshot: '.anthorum/conflicts/$id.remote',
    );
    final left = [conflict('a'), conflict('b'), conflict('c')];
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => SyncDashboardData(
            storageName: 'Vault',
            storageLocation: '/v',
            cloud: null,
            syncing: false,
            vaultOpen: true,
            desktopManaged: false,
            storageHealthy: true,
            conflicts: List.of(left),
            events: const [],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (item) async {
            opened.add(item.id);
            if (item.id == 'a') left.removeWhere((c) => c.id == 'a');
          },
          onResolveAll: (_) async => fail('no side was picked'),
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Resolve all 3'), 200);
    await tester.tap(find.text('Resolve all 3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review one by one'));
    await tester.pumpAndSettle();
    expect(opened, ['a', 'b']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a conflict settled with the one before is not opened', (
    tester,
  ) async {
    SyncConflict conflict(String id) => SyncConflict(
      id: id,
      path: 'notes/$id.typ',
      recordPath: '.anthorum/conflicts/$id.json',
      createdAt: DateTime.utc(2026, 8, 7),
      localExists: true,
      remoteExists: true,
      localSnapshot: '.anthorum/conflicts/$id.local',
      remoteSnapshot: '.anthorum/conflicts/$id.remote',
    );
    final left = [conflict('a'), conflict('b'), conflict('c')];
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => SyncDashboardData(
            storageName: 'Vault',
            storageLocation: '/v',
            cloud: null,
            syncing: false,
            vaultOpen: true,
            desktopManaged: false,
            storageHealthy: true,
            conflicts: List.of(left),
            events: const [],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (item) async {
            opened.add(item.id);
            left.removeWhere(
              (c) => c.id == item.id || item.id == 'a' && c.id == 'b',
            );
          },
          onResolveAll: (_) async => fail('no side was picked'),
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Resolve all 3'), 200);
    await tester.tap(find.text('Resolve all 3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review one by one'));
    await tester.pumpAndSettle();
    expect(opened, ['a', 'c']);
    await tester.pumpWidget(const SizedBox());
  });
}
