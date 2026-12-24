import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/disk_space_page.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/disk_report.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('disk_space ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: DiskSpacePage(
            storage: LocalVaultStorage(Directory.systemTemp),
            read: (_, _, _) async => demoDiskReport(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/disk_space_${brightness.name}.json',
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
