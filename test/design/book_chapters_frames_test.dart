// frames: book_chapters_sheet
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/book_progress.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/book_strip.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

NoteRef _chapter(String title) => NoteRef(
  id: title,
  path: 'notes/books/$title.typ',
  title: title,
  kind: 'chapter',
  outgoingLinks: const [],
);

final _chapters = [
  for (final title in [
    'The garden in winter',
    'Tools',
    'Soil',
    'Seeds',
    'First harvest',
  ])
    _chapter(title),
];

RecentNote _read(int chapter, double progress) => RecentNote(
  path: _chapters[chapter].path,
  openedAt: DateTime(2026, 1, 1 + chapter),
  progress: progress,
);

/// The chapters of a book, against its FigCraft frame.
void main() {
  for (final brightness in Brightness.values) {
    testWidgets('book_chapters_sheet ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            body: BookStrip(
              progress: BookProgress(_chapters, [
                _read(2, .4),
                _read(1, 1),
                _read(0, 1),
              ]),
              onRead: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('book-chapters')));
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/book_chapters_sheet_${brightness.name}.json',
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
