import 'dart:async';

// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/memory_vault.dart';
import '../support/notifications.dart';
import '../support/settle.dart';

Future<void> _emptyStartup() async {}

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();
  testWidgets('Stop hides the timer pill before the refresh completes', (
    tester,
  ) async {
    final storage = SlowScanVault();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() => vault.ensureCreated());
    var source =
        '#import "/_system/tylog.typ" as tylog\n\n#tylog.task(id: "a", text: "Task a")\n';
    source = setTaskClocked(source, 'a', [
      ClockEntry(
        start: DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 5))
            .toIso8601String(),
      ),
    ]);
    await storage.writeText('notes/a.typ', source);
    final index = await tester.runAsync(() => scanVaultStorage(storage));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.index = index;
    home.workspace.replaceNote('notes/a.typ', source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final pill = find.byKey(const ValueKey('task-clock-pill'));
    expect(pill, findsOneWidget);

    storage.hold = Completer<void>();
    await tester.tap(
      find.descendant(of: pill, matching: find.byTooltip('Stop timer')),
    );
    await settleUntil(
      tester,
      () => pill.evaluate().isEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(pill, findsNothing, reason: 'pill must not wait for the scan');
    storage.hold!.complete();
    // The pill must stay hidden once the scan's result is in.
    await settleUntil(
      tester,
      () => (home.workspace.index as VaultIndex).tasks.every(
        (task) => task.runningClock == null,
      ),
      pump: const Duration(milliseconds: 100),
    );
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}

