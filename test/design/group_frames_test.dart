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
import 'package:anthorum/widgets/join_sheet.dart';
import 'package:anthorum/widgets/share_with_sheet.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupCopy, GroupMember, GroupRole, GroupSpace;

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Shares in a group space (GW.1b) against its FigCraft frame, with a
/// made-up class group of three, three changes to send and one kept copy.
void main() {
  const space = GroupSpace(
    id: 'ux-group-project',
    name: 'UX group project',
    members: [
      GroupMember(
        id: 'teo',
        name: 'Teo',
        devices: {'t': 'Pixel 8'},
        knowsRoles: true,
      ),
      GroupMember(
        id: 'ana',
        name: 'Ana',
        role: GroupRole.read,
        knowsRoles: true,
      ),
      GroupMember(
        id: 'rui',
        name: 'Rui',
        devices: {'r1': 'P30', 'r2': 'Mac'},
        knowsRoles: true,
      ),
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
      final roles = <(String, GroupRole)>[];
      unawaited(
        showAppSheet<void>(
          page,
          builder: (_) => GroupSheet(
            space: space,
            me: 'teo',
            pending: 3,
            copies: const [copy],
            sentBefore: true,
            seen: {'ana': DateTime.now().subtract(const Duration(hours: 2))},
            deviceSeen: {
              'r1': DateTime.now().subtract(const Duration(days: 3)),
              'r2': DateTime.now().subtract(const Duration(minutes: 5)),
            },
            onSend: sent.add,
            onCopy: (c) => opened = c,
            onEnd: () {},
            onRole: (person, role) => roles.add((person.id, role)),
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
      await tester.tap(find.byType(Switch).first);
      await tester.tap(find.byType(Switch).last);
      expect(roles, [('ana', GroupRole.edit), ('rui', GroupRole.read)]);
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

  for (final brightness in Brightness.values) {
    testWidgets('join_sheet ${brightness.name} frame', (tester) async {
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
      const people = [
        GroupMember(id: 'teo', name: 'Teo'),
        GroupMember(id: 'ana', name: 'Ana'),
      ];
      var answer = askWhoJoins(page, 'Trip to Bergen', people);
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/join_sheet_${brightness.name}.json',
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
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      expect((await answer)?.id, 'ana');

      answer = askWhoJoins(page, 'Trip to Bergen', people);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Rosa');
      await tester.pump();
      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();
      expect((await answer)?.name, 'Rosa');
    });
  }

  const trip = GroupSpace(
    id: 'trip',
    name: 'Trip to Bergen',
    members: [
      GroupMember(id: 'teo', name: 'Teo'),
      GroupMember(id: 'ana', name: 'Ana', leftAt: 5),
    ],
    endedAt: 7,
  );

  for (final brightness in Brightness.values) {
    testWidgets('group_end_dialog ${brightness.name} frame', (tester) async {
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
      final answer = askGroupEnd(
        page,
        GroupEndDialog.before(trip, forEveryone: false),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/group_end_dialog_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        unordered: const {'Keep it'},
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(await answer, GroupEndAnswer.remove);
      for (final forEveryone in [true, false]) {
        final alone = askGroupEnd(
          page,
          GroupEndDialog.before(
            trip,
            forEveryone: forEveryone,
            connected: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('tell the others yourself'), findsOneWidget);
        await tester.tap(find.text('Keep it'));
        await tester.pumpAndSettle();
        expect(await alone, isNull);
      }
    });
  }

  test('an ended vault says who ended it and who has not heard it', () {
    expect(
      GroupEndDialog.after(trip, me: 'ana').text,
      'Teo deleted it for everyone. You can keep your copy or remove it.',
    );
    expect(
      GroupEndDialog.after(trip, me: 'teo', waiting: const ['P30', 'Mac']).text,
      'You deleted it for everyone. P30 and Mac have not heard it yet: keep '
      'your copy until then.',
    );
  });

  testWidgets('nothing to send leaves Send changes off, no kept section', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GroupSheet(
              space: space,
              me: 'rui',
              pending: 0,
              copies: const [],
              onSend: (_) => fail('sent with nothing to send'),
              onCopy: (_) {},
              onEnd: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('Nothing new to send'), findsOneWidget);
    expect(find.text('Rui (you)'), findsOneWidget);
    expect(find.text('Owner · Pixel 8 · not seen yet'), findsOneWidget);
    expect(find.text('Kept both'), findsNothing);
    await tester.tap(find.text('Send changes'));
  });
}
