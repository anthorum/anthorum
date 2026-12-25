import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';

SyncDashboardData _data(List<String> skippedPaths) => SyncDashboardData(
  storageName: 'TyLog',
  storageLocation: 'TyLog',
  cloud: null,
  syncing: false,
  vaultOpen: true,
  desktopManaged: false,
  storageHealthy: true,
  conflicts: const [],
  events: const [],
  result: SyncResult(
    trigger: 'test',
    uploaded: 0,
    downloaded: 0,
    skipped: skippedPaths.length,
    conflicts: 0,
    remoteCount: 0,
    skippedPaths: skippedPaths,
  ),
);

Widget _dashboard(List<String> skippedPaths) => MaterialApp(
  home: SyncDashboardScreen(
    load: () async => _data(skippedPaths),
    onSync: () async {},
    onConfigure: () async => true,
    onResolve: (_) async {},
    onResolveAll: (_) async {},
    onCopyDiagnostics: () async {},
  ),
);

void main() {
  testWidgets('shows skipped paths from the last sync result', (tester) async {
    await tester.pumpWidget(_dashboard(['notes/a: b.typ']));
    await tester.pump();
    await tester.pump();

    expect(find.text('1 files skipped on this computer'), findsOneWidget);
    expect(
      find.textContaining('Windows cannot use these names:'),
      findsOneWidget,
    );
    expect(find.textContaining('notes/a: b.typ'), findsOneWidget);
  });

  testWidgets('hides the skipped paths card when none were skipped', (
    tester,
  ) async {
    await tester.pumpWidget(_dashboard(const []));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('sync-skipped-card')), findsNothing);
  });
}
