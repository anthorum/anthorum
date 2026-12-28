// frame: outside_reader
import 'dart:typed_data';

import 'package:anthorum/import/outside_file.dart';
import 'package:anthorum/widgets/book_view.dart';
import 'package:anthorum/widgets/outside_reader.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
import 'support/screen_compare.dart';

/// A made-up book, as FB2.
const _fb2 = '''<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
<description><title-info><book-title>The Harbour</book-title></title-info></description>
<body><section><title><p>The stairs</p></title>
<p>Forty steps lead to the town.</p></section></body>
</FictionBook>''';

void main() {
  for (final mode in Brightness.values) {
    testWidgets('outside_reader ${mode.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(mode),
          home: OutsideReaderScreen(
            file: OutsideFile(
              'harbour.fb2',
              Uint8List.fromList(_fb2.codeUnits),
            ),
            places: const [
              (id: 'mine', name: 'My notes'),
              (id: 'trip', name: 'Trip together'),
            ],
            place: 'mine',
            onKeep: (_) async => true,
            onTurnIntoPages: (_, _) async => true,
          ),
        ),
      );
      // The book is read in an isolate.
      for (
        var i = 0;
        i < 300 && find.byType(BookView).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('outside_reader', mode)),
        brightness: mode,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.pumpWidget(const SizedBox());
    });
  }
}
