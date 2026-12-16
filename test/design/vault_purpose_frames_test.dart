// frame: first_run_purpose
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/vault_purpose_sheet.dart';
import 'package:anthorum_core/anthorum_core.dart' show vaultPurposes;

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The purpose sheet a new vault opens with (CX.6) against its frame.
void main() {
  test('every purpose on the sheet is a anthorum_core vault purpose', () {
    expect(
      [for (final (id, _, _, _) in VaultPurposeSheet.purposes) id],
      vaultPurposes.keys.toList(),
    );
  });

  testWidgets('a tap returns the purpose, closing returns null', (
    tester,
  ) async {
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    var picked = askVaultPurpose(page);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('vault-purpose-family')));
    await tester.pumpAndSettle();
    expect(await picked, 'family');
    picked = askVaultPurpose(page);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(await picked, isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('first_run_purpose ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Builder(
            builder: (context) {
              page = context;
              return const Scaffold();
            },
          ),
        ),
      );
      unawaited(askVaultPurpose(page));
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/'
                      'first_run_purpose_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
