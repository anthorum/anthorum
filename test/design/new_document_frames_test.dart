import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/widgets/new_document_sheet.dart';
import 'package:anthorum_core/anthorum_core.dart' show DocumentTemplate;

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// More -> New document (DV.2) against its FigCraft frame, with made-up
/// templates: two in `templates/iade/…`, one an extension ships.
void main() {
  const templates = [
    DocumentTemplate(
      folder: 'templates/iade-assignment',
      name: 'IADE assignment',
      main: 'main.typ',
      description: 'Course work, cover page',
      style: 'apa',
    ),
    DocumentTemplate(
      folder: 'templates/iade',
      name: 'IADE dissertation',
      main: 'main.typ',
      description: "Master's dissertation",
      style: 'apa',
    ),
    DocumentTemplate(
      folder: 'templates/research',
      name: 'Lab report',
      main: 'report.typ',
      description: 'From the Research extension',
      style: 'ieee',
    ),
  ];

  for (final (frame, brightness) in [
    for (final frame in ['new_document_sheet', 'new_document_empty'])
      for (final brightness in Brightness.values) (frame, brightness),
  ]) {
    testWidgets('$frame ${brightness.name} frame', (tester) async {
      final empty = frame == 'new_document_empty';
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
      DocumentTemplate? picked;
      unawaited(
        showAppSheet<DocumentTemplate>(
          page,
          builder: (_) => NewDocumentSheet(
            templates: empty ? const [] : templates,
            addTemplate: () async => templates[1],
          ),
        ).then((value) => picked = value),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/${frame}_${brightness.name}.json',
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
      // The button adds a template, and the list shows it.
      if (empty) {
        await tester.tap(find.text('Add a template'));
        await tester.pumpAndSettle();
        expect(find.text('No templates yet'), findsNothing);
      }
      await tester.tap(find.text('IADE dissertation'));
      await tester.pumpAndSettle();
      expect(picked?.folder, 'templates/iade');
    });
  }
}
