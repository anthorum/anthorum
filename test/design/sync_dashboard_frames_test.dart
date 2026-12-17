import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The Sync dashboard of a vault that lives only on this device, against its
/// FigCraft frame: status card, folder, Nextcloud, and the diagnostics share
/// with its hint (desktop persona round 2026-12-17).
Map<String, Object?> _spec(Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/sync_dashboard_page_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('sync_dashboard_page ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncDashboardScreen(
            load: () async => SyncDashboardData(
              storageName: 'Journal',
              storageLocation: '/home/mara/Journal',
              cloud: null,
              syncing: false,
              vaultOpen: true,
              desktopManaged: false,
              storageHealthy: true,
              conflicts: const [],
              events: const [],
            ),
            onSync: () async {},
            onConfigure: () async => true,
            onResolve: (_) async {},
            onResolveAll: (_) async {},
            onCopyDiagnostics: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec(brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
