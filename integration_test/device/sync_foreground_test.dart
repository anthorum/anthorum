import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:anthorum_ui/vault_storage.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // The service has no state the app can read back: this checks that Android
  // accepts each call. What the notification shows is looked at by a person.
  testWidgets('Android foreground sync service starts, updates, and stops', (
    tester,
  ) async {
    const holdSeconds = int.fromEnvironment('ANTHORUM_FOREGROUND_HOLD_SECONDS');

    await expectLater(
      AndroidTreeVaultStorage.startSyncForeground(
        detail: '1/2 · notes/first.typ',
      ),
      completes,
    );
    await expectLater(
      AndroidTreeVaultStorage.updateSyncForeground(
        detail: '2/2 · notes/second.typ',
      ),
      completes,
    );
    if (holdSeconds > 0) {
      await Future<void>.delayed(Duration(seconds: holdSeconds));
    }
    await expectLater(AndroidTreeVaultStorage.stopSyncForeground(), completes);
    // `skip:`, not an early `return`: a bare return reports a PASS for a test
    // that never executed, which is how several tests here rotted unnoticed.
  }, skip: !Platform.isAndroid);
}
