import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum/group_spaces.dart' show GroupFile;
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/group_sheet.dart';
import 'package:anthorum/widgets/join_sheet.dart';
import 'package:anthorum/widgets/person_sheet.dart';
import 'package:anthorum/widgets/share_with_sheet.dart';
import 'package:anthorum/widgets/vault_page.dart';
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

  const entry = VaultEntry(
    id: 'ux-group-project',
    name: 'UX group project',
    path: '/ux',
    storageKind: 'app-local',
  );

  void nop() {}

  for (final brightness in Brightness.values) {
    Future<void> frame(WidgetTester tester, String name, Widget page) async {
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: anthorumTheme(brightness), home: page),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/${name}_${brightness.name}.json',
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
    }

    PeerEntry peer(String id, String name, Duration ago) => PeerEntry(
      nodeId: id,
      name: name,
      pairedAt: DateTime.utc(2026),
      lastSyncAt: DateTime.now().toUtc().subtract(ago),
    );

    testWidgets('vault_page ${brightness.name} frame', (tester) async {
      await frame(
        tester,
        'vault_page',
        VaultPage(
          facts: VaultFacts(
            VaultEntry(
              id: 'journal',
              name: 'Journal',
              path: '/journal',
              storageKind: 'app-local',
              peers: [peer('mac', 'MacBook Air', const Duration(minutes: 2))],
            ),
          ),
          isOpen: true,
          device: 'phone',
          status: 'Open · synced 2 min ago',
          backupLine: 'Nextcloud · synced 2 min ago',
          actions: VaultPageActions(
            open: nop,
            share: nop,
            sendPages: nop,
            addDevice: nop,
            openDevice: (_) {},
            backup: nop,
            syncDetails: nop,
            disconnect: nop,
            remove: nop,
          ),
        ),
      );
    });

    testWidgets('vault_page_shared ${brightness.name} frame', (tester) async {
      final sent = <GroupFile>[];
      GroupCopy? opened;
      final tapped = <String>[];
      await frame(
        tester,
        'vault_page_shared',
        VaultPage(
          facts: const VaultFacts(entry, group: space, me: 'teo'),
          isOpen: false,
          device: 'phone',
          status: 'Synced 5 min ago',
          backupLine: 'No copy on a server yet',
          seen: {
            'ana': DateTime.now().subtract(const Duration(hours: 2)),
            'rui': DateTime.now().subtract(const Duration(minutes: 5)),
          },
          pending: 3,
          copies: const [copy],
          sentBefore: true,
          actions: VaultPageActions(
            open: nop,
            share: nop,
            sendPages: nop,
            addDevice: nop,
            backup: nop,
            syncDetails: nop,
            disconnect: nop,
            remove: nop,
            sendFile: sent.add,
            settleCopy: (c) => opened = c,
            openPerson: (person) => tapped.add(person.id),
          ),
        ),
      );
      await tester.tap(find.text('Send changes'));
      await tester.tap(find.text('Send last changes again'));
      await tester.tap(find.text('02-research.typ'));
      expect(sent, [GroupFile.changes, GroupFile.lastChanges]);
      expect(opened?.of, 'notes/02-research.typ');
      await tester.tap(find.text('Ana'));
      await tester.tap(find.text('Rui'));
      expect(tapped, ['ana', 'rui']);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('person_sheet ${brightness.name} frame', (tester) async {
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
      final answer = showAppSheet<BoxRight>(
        page,
        builder: (_) => const PersonSheet(
          name: 'Marco',
          right: BoxRight.edit,
          mine: true,
        ),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/person_sheet_${brightness.name}.json',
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
      await tester.tap(find.text('Can comment'));
      await tester.pumpAndSettle();
      expect(await answer, BoxRight.comment);
    });
  }

  testWidgets('the owner’s own row says Owner and changes nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PersonSheet(name: 'Ana', right: BoxRight.owner, mine: true),
        ),
      ),
    );
    expect(find.text('Owner'), findsOneWidget);
    expect(find.text('Can edit'), findsNothing);
    expect(find.text('Can comment'), findsNothing);
    expect(find.text('Reads only'), findsNothing);
  });

  testWidgets('an app too old leaves the rights off and says why', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PersonSheet(
            name: 'Marco',
            right: BoxRight.edit,
            mine: true,
            rolesOn: false,
          ),
        ),
      ),
    );
    expect(
      find.text('Rights do not count yet: someone’s app is too old'),
      findsOneWidget,
    );
    for (final right in ['Can edit', 'Can comment', 'Reads only']) {
      final tile = tester.widget<AppTile>(find.widgetWithText(AppTile, right));
      expect(tile.enabled, isFalse);
    }
  });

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

  for (final brightness in Brightness.values) {
    testWidgets('add_person_dialog ${brightness.name} frame', (tester) async {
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
      unawaited(askAddPerson(page, 'Journal', pages: 42));
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/add_person_dialog_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        unordered: const {'Cancel'},
      );
      expect(result.ok, isTrue, reason: result.toString());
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
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VaultPage(
          facts: const VaultFacts(entry, group: space, me: 'rui'),
          isOpen: true,
          device: 'phone',
          status: '',
          backupLine: '',
          actions: VaultPageActions(
            sendFile: (_) => fail('sent with nothing to send'),
          ),
        ),
      ),
    );
    expect(find.text('Send changes'), findsNothing);
    expect(find.text('Rui (you)'), findsOneWidget);
    expect(find.text('Owner · Pixel 8 · not seen yet'), findsOneWidget);
    expect(find.text('Kept both'), findsNothing);
  });
}
