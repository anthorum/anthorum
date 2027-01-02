// #48.8: pixel goldens. Fonts and smoothing differ between machines, so they
// run only where GOLDENS=1 (the macOS CI job) and their PNGs are made there:
// Actions → Integration → Run workflow with update_goldens.
@Tags(['golden'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/vaults_sheet.dart';

final _skip = Platform.environment['GOLDENS'] == '1'
    ? false
    : 'goldens run on the macOS CI job (GOLDENS=1)';

Widget _frame(Brightness brightness, Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: anthorumTheme(brightness),
  home: Scaffold(
    body: Align(alignment: Alignment.bottomCenter, child: child),
  ),
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('vaults sheet, ${brightness.name}', skip: _skip != false, (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _frame(
          brightness,
          VaultsSheet(
            vaults: const [
              VaultFacts(
                VaultEntry(
                  id: 'a',
                  name: 'TyLogVault',
                  path: '/Users/me/TyLogVault',
                ),
              ),
              VaultFacts(
                VaultEntry(
                  id: 'b',
                  name: 'Phone',
                  path: '',
                  storageKind: 'android-tree',
                  treeUri: 'content://x/tree/primary%3ADownload%2FTyLog',
                ),
              ),
            ],
            activeVaultId: 'a',
            onAddVault: () {},
            onVault: (_) {},
            onAbout: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/vaults_sheet_${brightness.name}.png'),
      );
    });
  }
}
