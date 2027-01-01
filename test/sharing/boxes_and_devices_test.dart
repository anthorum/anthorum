import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// One box of each kind: my own, a shared one, one only here and one that is
/// only read; my tablet was not seen for days and pages wait for it.
SyncOverview _data() {
  final now = DateTime.now().toUtc();
  PeerEntry peer(String id, String name, Duration ago) => PeerEntry(
    nodeId: id,
    name: name,
    pairedAt: now.subtract(const Duration(days: 30)),
    lastSyncAt: now.subtract(ago),
    confirmedAt: now.subtract(ago),
    confirms: true,
  );
  const days = Duration(days: 5, minutes: 1);
  const hours = Duration(hours: 2, minutes: 1);
  final journal = VaultEntry(
    id: 'journal',
    name: 'Journal',
    path: '/v/journal',
    peers: [peer('tablet', 'Old tablet', days)],
  );
  final family = VaultEntry(
    id: 'family',
    name: 'Family tree',
    path: '/v/family',
    peers: [peer('marco', "Marco's phone", hours)],
  );
  const thesis = VaultEntry(id: 'thesis', name: 'Thesis', path: '/v/thesis');
  final recipes = VaultEntry(
    id: 'recipes',
    name: 'Recipes',
    path: '/v/recipes',
    shareSource: peer('ana', "Ana's laptop", hours),
  );
  final group =
      GroupSpace.ownedBy(
        const GroupMember(id: 'me', name: 'Me'),
        id: 'family',
        name: 'Family tree',
        now: now,
      );
  return SyncOverview.build(
    [journal, family, thesis, recipes],
    activeId: 'journal',
    waiting: const {
      'journal': {
        'tablet': {'a.typ', 'b.typ', 'c.typ'},
      },
    },
    facts: {
      'family': VaultFacts(
        family,
        me: 'me',
        group: GroupSpace(
          id: group.id,
          name: group.name,
          rolesAt: group.rolesAt,
          members: [
            ...group.members,
            GroupMember(
              id: 'marco',
              name: 'Marco',
              knowsRoles: true,
              devices: {groupDeviceId('marco'): "Marco's phone"},
            ),
          ],
        ),
      ),
      'recipes': VaultFacts(
        recipes,
        share: const ShareSpaceRecord(
          id: 'recipes',
          name: 'Recipes',
          owner: 'Ana',
          ownerId: 'ana',
          version: 1,
          builtAt: '2026-01-01',
          files: {},
        ),
      ),
    },
  );
}

/// [text] in the card of [card] that has [title] in it.
Finder _in(Type card, String title, String text) => find.descendant(
  of: find.widgetWithText(card, title),
  matching: find.text(text),
);

void main() {
  testWidgets('every kind of box, by box and by device', (tester) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = _data();
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: SyncOverviewPage(
          boxes: true,
          load: () async => data,
          actions: SyncActions(
            setTags: (_, _) async {},
            giveVault: (_, nodes) async => nodes.length,
          ),
          onVault: (id) async => opened.add(id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Boxes: state, devices and people of each.
    for (final (box, text) in [
      ('Journal', '3 pages wait for Old tablet'),
      ('Journal', 'last seen 5 d ago · 3 pages wait'),
      ('Journal', 'Only you'),
      ('Family tree', 'Same everywhere · 2 h ago'),
      ('Family tree', "Marco's phone"),
      ('Family tree', 'can edit · last seen 2 h ago'),
      ('Thesis', 'Only on this phone · no copy'),
      ('Recipes', 'From Ana · you can only read it'),
      ('Recipes', "Ana's laptop"),
      ('Recipes', 'keeps it'),
      ('Recipes', 'Add a device of mine'),
    ]) {
      expect(_in(BoxCard, box, text), findsOneWidget, reason: '$box: $text');
    }
    await tester.tap(find.text('Thesis'));
    await tester.pumpAndSettle();
    expect(opened, ['thesis']);

    // Devices: the same four under the devices that have them, or not.
    await tester.tap(find.text('Devices · 3'));
    await tester.pumpAndSettle();
    for (final name in ['Journal', 'Family tree', 'Thesis', 'Recipes']) {
      expect(_in(PlaceCard, 'This phone', name), findsOneWidget);
    }
    expect(_in(PlaceCard, 'This phone', '4 boxes'), findsOneWidget);
    expect(
      _in(PlaceCard, 'This phone', '3 pages wait for Old tablet'),
      findsOneWidget,
    );
    for (final (device, text) in [
      ('Old tablet', 'Yours · last seen 5 d ago'),
      ('Old tablet', 'Journal'),
      ('Old tablet', '3 pages wait'),
      ('Old tablet', 'Family tree'),
      ('Old tablet', 'Thesis'),
      ("Marco's phone", 'Marco · last seen 2 h ago'),
      ("Marco's phone", 'Family tree'),
      ("Ana's laptop", 'Ana · last seen 2 h ago'),
      ("Ana's laptop", 'Recipes'),
      ("Ana's laptop", 'You can only read it'),
    ]) {
      expect(
        _in(DeviceCard, device, text),
        findsOneWidget,
        reason: '$device: $text',
      );
    }
    // A box someone else keeps is not one of mine to give.
    expect(_in(DeviceCard, 'Old tablet', 'Recipes'), findsNothing);
  });
}
