// frame: library_search_elsewhere
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Search opened from a Library tab that has no hits, while other tabs do
/// (persona finding J-004), against its frame.
void main() {
  PkmsSearchResult hit(String title, String kind) => PkmsSearchResult(
    id: title,
    path: 'notes/$title.typ',
    title: title,
    kind: kind,
    tags: const [],
    score: 0,
  );

  for (final brightness in Brightness.values) {
    testWidgets('library_search_elsewhere ${brightness.name} frame', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => [
              hit('Winter walks', 'article'),
              hit('Buy winter tyres', 'task'),
              hit('Book the winter cabin', 'task'),
            ],
            problems: const [],
            onOpenNote: (_) {},
            initialKind: 'Notes',
            initialQuery: 'winter',
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/'
                      'library_search_elsewhere_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        // Centred beside a two-line text, so it sits between its lines.
        unordered: const {'Show all'},
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
