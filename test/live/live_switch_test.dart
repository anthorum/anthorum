import 'package:anthorum/widgets/sync_dashboard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SyncDashboardData _data({required int paired, bool? liveOn}) =>
    SyncDashboardData(
      storageName: 'Vault',
      storageLocation: 'App storage',
      cloud: null,
      syncing: false,
      vaultOpen: true,
      desktopManaged: false,
      storageHealthy: true,
      conflicts: const [],
      events: const [],
      pairedDevices: paired,
      liveOn: liveOn,
    );

Widget _page(
  SyncDashboardData Function() data, {
  Future<void> Function(bool on)? onLive,
}) => MaterialApp(
  home: SyncDashboardScreen(
    load: () async => data(),
    onSync: () async {},
    onConfigure: () async => true,
    onResolve: (_) async {},
    onResolveAll: (_) async {},
    onCopyDiagnostics: () async {},
    onDevices: () async {},
    onLive: onLive,
  ),
);

void main() {
  testWidgets('the Typing together switch is off and turns on', (tester) async {
    var on = false;
    await tester.pumpWidget(
      _page(
        () => _data(paired: 1, liveOn: on),
        onLive: (next) async => on = next,
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(SwitchListTile, 'Typing together');
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(on, isTrue);
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
  });

  testWidgets('no paired device, no switch', (tester) async {
    await tester.pumpWidget(
      _page(() => _data(paired: 0), onLive: (_) async {}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Typing together'), findsNothing);
  });
}
