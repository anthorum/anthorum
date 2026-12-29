import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/widgets/proposed_entities.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

Map<String, Object?> _spec(Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/incoming_new_page_type_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('incoming_new_page_type ${brightness.name} frame', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? created;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            body: ProposedEntitySheet(
              entity: ProposedEntity(
                key: 'nextcloud',
                name: 'Nextcloud',
                type: 'organization',
                typeVotes: const {'organization': 20},
                notes: {for (var i = 0; i < 20; i++) 'daily/$i.typ'},
                sources: const {'daily', 'screenshots'},
                days: const {},
                surfaces: const ['Nextcloud'],
                score: 1,
              ),
              mentions: const [
                (
                  path: 'daily/2026-12-10.typ',
                  title: '2026-12-10',
                  subtitle: 'daily',
                  line: 'Moved the photo backup to Nextcloud',
                ),
              ],
              onCreate: (type) => created = type,
              onAddToPage: () {},
              onReject: () {},
            ),
          ),
        ),
      );
      // the owner: Nextcloud is software too; the sheet offers it.
      await tester.tap(find.byKey(const ValueKey('proposed-chip-software')));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec(brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.byKey(const ValueKey('proposed-sheet-create')));
      expect(created, 'software');
    });
  }
}
