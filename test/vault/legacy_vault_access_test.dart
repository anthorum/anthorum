import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 0.43.0 asked for vault folder access again on Android: start-up checked
/// for `.anthorum/settings.json` before anything had moved a pre-rename
/// `.tylog/` folder, and took the missing file for lost access. The start-up
/// code must move the old folder first. The move itself is tested in
/// packages/anthorum_core/test/scanner/vault_state_rename_test.dart; the Android
/// start-up path needs a platform channel, so this checks the order in source.
void main() {
  test('start-up adopts .tylog before it checks for the settings file', () {
    final source = File(
      'lib/app_mobile/vault_lifecycle.dart',
    ).readAsStringSync();
    final open = source.indexOf('Future<void> open()');
    final adopt = source.indexOf('adoptLegacyVaultState(storage)', open);
    final check = source.indexOf('storage.exists(Vault.settingsPath)', open);
    expect(open, isNonNegative);
    expect(adopt, isNonNegative);
    expect(check, greaterThan(adopt));
  });
}
