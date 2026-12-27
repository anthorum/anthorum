import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/group_spaces.dart' show GroupFile;
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/group_sheet.dart';
import 'package:anthorum/widgets/share_with_sheet.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupCopy, GroupMember, GroupSpace;

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Shares in a group space (GW.1b) against its FigCraft frame, with a
/// made-up class group of three, three changes to send and one kept copy.
void main() {
  const space = GroupSpace(
    id: 'ux-group-project',
    name: 'UX group project',
    members: [
      GroupMember(id: 'teo', name: 'Teo', transports: ['p2p', 'github']),
      GroupMember(id: 'ana', name: 'Ana', transports: ['file']),
      GroupMember(id: 'rui', name: 'Rui', transports: ['nextcloud']),
    ],
  );
  const GroupCopy copy = (
    copy: 'notes/02-research (from Ana).typ',
    of: 'notes/02-research.typ',
    from: 'ana',
  );

  for (final brightness in Brightness.values) {
    testWidgets('group_sheet ${brightness.name} frame', (tester) async {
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
      final sent = <GroupFile>[];
      GroupCopy? opened;
      unawaited(
        showAppSheet<void>(
          page,
          builder: (_) => GroupSheet(
            space: space,
            me: 'teo',
            pending: 3,
            copies: const [copy],
            sentBefore: true,
            onSend: sent.add,
            onCopy: (c) => opened = c,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/group_sheet_${brightness.name}.json',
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
      await tester.tap(find.text('Send changes'));
      await tester.tap(find.text('Send last changes again'));
      await tester.ensureVisible(find.text('02-research.typ'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('02-research.typ'));
      expect(sent, [GroupFile.changes, GroupFile.lastChanges]);
      expect(opened?.of, 'notes/02-research.typ');
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('share_with_sheet ${brightness.name} frame', (tester) async {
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
      unawaited(
        showAppSheet<Object>(
          page,
          isScrollControlled: true,
          builder: (_) => ShareWithSheet(
            open: 'Journal',
            others: [
              VaultEntry(
                id: 'trip',
                name: 'Family trip',
                path: '/trip',
                storageKind: 'app-local',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/share_with_sheet_${brightness.name}.json',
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

  testWidgets('nothing to send leaves Send changes off, no kept section', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GroupSheet(
              space: space,
              me: 'ana',
              pending: 0,
              copies: const [],
              onSend: (_) => fail('sent with nothing to send'),
              onCopy: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('Nothing new to send'), findsOneWidget);
    expect(find.text('Ana (you)'), findsOneWidget);
    expect(find.text('Kept both'), findsNothing);
    await tester.tap(find.text('Send changes'));
  });
}
