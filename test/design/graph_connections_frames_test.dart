// frame: graph_connections_sheet
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/widgets/graph_connections_sheet.dart';

import '../support/connections_box.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Graph > a chosen page > How it connects, against its FigCraft frame.
void main() {
  Future<void> open(WidgetTester tester, Brightness brightness) async {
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
    final index = connectionsBox();
    unawaited(
      showAppSheet<String>(
        page,
        isScrollControlled: true,
        builder: (_) => GraphConnectionsSheet(
          index: index,
          page: index.notesByPath['notes/plan.typ']!,
          now: DateTime(2026, 12, 24),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('graph_connections_sheet ${brightness.name} frame', (
      tester,
    ) async {
      await open(tester, brightness);
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/graph_connections_sheet_${brightness.name}.json',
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
