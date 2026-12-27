import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/task_pictures.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('task_pictures_page ${brightness.name}', (tester) async {
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/task_pictures_page_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      tester.view.physicalSize = const Size(360, 776);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: TaskPicturesPage(
            title: 'Wire the hub',
            pictures: const ['assets/a.jpg', 'assets/b.jpg'],
            read: (_) async => null,
            onChanged: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      // Without its file, a picture says so instead of leaving a blank page.
      expect(find.text('Not on this device yet'), findsOneWidget);
    });
  }
}
