// Feature: vaults
import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupRole,
        GroupSpace,
        groupDeviceId,
        groupMemberId,
        joinMembers,
        readGroupSpace,
        setGroupRole,
        writeGroupMe;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/load_view.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/vault_storage.dart' show VaultStorage;
import '../box_facts.dart';
import '../group_spaces.dart';
import '../p2p/sync_overview.dart';
import '../vault.dart' show Vault;
import '../vault_registry.dart';
import '../widgets/add_to_box_page.dart';
import '../widgets/group_sheet.dart';
import '../widgets/join_sheet.dart';
import '../widgets/send_group_file.dart';
import '../widgets/settings/sync_overview_page.dart';
import 'home_flow.dart';

/// What [AddToBoxFlow] needs from the home screen besides [HomeHost].
abstract interface class AddToBoxHost implements HomeHost {
  Future<String?> askText(String title, {String? initialValue});

  /// The pairing page of one box, which does not become the open one.
  Future<void> showDevicesFor(String vaultId);

  ({SyncActions actions, Future<SyncOverview> Function() load}) syncPages(
    VaultRegistry registry,
  );
}

/// A box that is shared now, and who this person is in it.
typedef _Shared = ({VaultStorage storage, GroupSpace space, String me});

/// Adds a device or a person to any box. The open box stays the open one.
class AddToBoxFlow extends HomeFlow<AddToBoxHost> {
  AddToBoxFlow(super.home);

  /// The Add page of [entry]; returns when it is closed.
  Future<void> show(VaultEntry entry) async {
    if (vaultRegistry == null || !context.mounted) return;
    // A closed box is written to without opening it: never into a folder
    // that is not there.
    if (entry.storageKind != 'android-tree' &&
        !Directory(entry.path).existsSync()) {
      showSnack(
        context,
        '${entry.name} did not open: its folder is not there.',
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _AddRoute(flow: this, entry: entry),
      ),
    );
  }

  /// Whether [entry] is the one the workspace has.
  bool _isOpen(VaultEntry entry) =>
      vaultRegistry?.activeId == entry.id &&
      workspace.entry?.id == entry.id &&
      vault != null;

  VaultStorage _storage(VaultEntry entry) =>
      (_isOpen(entry) ? vault! : Vault.withStorage(entry.storage))
          .markedStorage;

  Future<AddChoices> _choices(VaultEntry entry, String word) async {
    final registry = vaultRegistry!;
    final data = await home.syncPages(registry).load();
    final facts = await boxFacts(registry.entries);
    final box = facts.firstWhere((f) => f.entry.id == entry.id);
    final shown = data.vaults.firstWhere((v) => v.id == entry.id);
    bool canGive(OverviewDevice device) =>
        device.links.any((link) => link.kind == DeviceLinkKind.sync) &&
        !device.links.any((link) => link.vaultId == entry.id);

    // Who is in another box of mine and not in this one. By the person's id:
    // two people with one name stay two, each with their own devices.
    final here = {for (final p in box.others) p.id};
    final known = <String, (GroupMember, Map<String, String>)>{};
    for (final other in facts) {
      for (final person in other.others) {
        if (here.contains(person.id)) continue;
        final before = known[person.id]?.$2 ?? const <String, String>{};
        known[person.id] = (person, {...before, ...person.devices});
      }
    }
    return AddChoices(
      name: entry.name,
      where: box.line(word),
      keeper: shown.keeper,
      fromShare: shown.sharedFrom != null,
      roles: box.group == null || box.group!.ownerId == box.me,
      devices: [
        for (final device in data.devices)
          if (device.owner == null && canGive(device)) device,
      ],
      people: [
        for (final (person, devices) in known.values)
          KnownPerson(
            member: GroupMember(
              id: person.id,
              name: person.name,
              knowsRoles: true,
              devices: devices,
            ),
            nodeIds: [
              for (final device in data.devices)
                if (devices.containsKey(groupDeviceId(device.nodeId)) &&
                    canGive(device))
                  device.nodeId,
            ],
          ),
      ],
    );
  }

  Future<int> _give(VaultEntry entry, List<String> nodeIds) async =>
      await home
          .syncPages(vaultRegistry!)
          .actions
          .giveVault
          ?.call(entry.id, nodeIds) ??
      0;

  Future<void> _giveDevice(VaultEntry entry, OverviewDevice device) async {
    final offered = await _give(entry, [device.nodeId]);
    if (!context.mounted) return;
    showSnack(
      context,
      offered > 0
          ? 'Offered to ${device.name}. Accept it there in Settings > Devices.'
          : '${device.name} was not reachable. Try again when it is on.',
    );
  }

  Future<void> _newDevice(VaultEntry entry) => home.showDevicesFor(entry.id);

  Future<void> _changed(VaultEntry entry) async {
    if (!_isOpen(entry)) return;
    await workspace.reloadGroupRole();
    home.queueCloudSync();
  }

  /// Makes [entry] a shared box if it is not one yet: the same box, which
  /// from now on has a list of people. Null when the person gave up.
  Future<_Shared?> _shared(VaultEntry entry) async {
    if (_isOpen(entry) && !await saveToLeave()) return null;
    final storage = _storage(entry);
    var space = await readGroupSpace(storage);
    if (space == null) {
      if (!context.mounted) return null;
      final you = await askAddPerson(
        context,
        entry.name,
        pages: _isOpen(entry) ? workspace.index?.notesByPath.length : null,
      );
      if (you == null) return null;
      await shareOwnVault(storage, name: entry.name, you: you);
      await _changed(entry);
      space = (await readGroupSpace(storage))!;
    }
    final me = await groupMeOrAsk(
      storage,
      space,
      askWho: (name, people) async =>
          context.mounted ? askWhoJoins(context, name, people) : null,
    );
    return me == null ? null : (storage: storage, space: space, me: me);
  }

  /// Puts [person] on the list of the box, to edit or only read.
  Future<void> _list(
    VaultEntry entry,
    _Shared box,
    GroupMember person,
    GroupRole role,
  ) async {
    // Someone with my own name is still another person.
    final member = person.id != box.me
        ? person
        : GroupMember(
            id: '${person.id}-2',
            name: person.name,
            knowsRoles: true,
            devices: person.devices,
          );
    try {
      await joinMembers(box.storage, member);
    } finally {
      // joinMembers is the joining side; this device stays who it was.
      await writeGroupMe(box.storage, box.me);
    }
    if (box.space.ownerId == box.me) {
      await setGroupRole(box.storage, member.id, role, now: DateTime.now());
    }
    await _changed(entry);
  }

  /// Offers the box to the person's devices; without one that took it, the
  /// invitation goes as a file.
  Future<void> _addKnown(
    VaultEntry entry,
    KnownPerson person,
    GroupRole role,
  ) async {
    final box = await _shared(entry);
    if (box == null) return;
    await _list(entry, box, person.member, role);
    final offered = person.nodeIds.isEmpty
        ? 0
        : await _give(entry, person.nodeIds);
    final space = await readGroupSpace(box.storage);
    if (!context.mounted || space == null) return;
    if (offered > 0) {
      showSnack(
        context,
        'Offered to ${person.member.name}. They accept it in '
        'Settings > Devices.',
      );
      return;
    }
    await sendGroupFileSaying(
      context,
      box.storage,
      space,
      GroupFile.invite,
      memberId: box.me,
    );
  }

  Future<void> _addNew(VaultEntry entry, GroupRole role) async {
    final box = await _shared(entry);
    if (box == null) return;
    // Who only reads has to be on the list before they join.
    if (role == GroupRole.read && box.space.ownerId == box.me) {
      final name = await home.askText('Their name');
      if (name == null || name.isEmpty) return;
      await _list(
        entry,
        box,
        GroupMember(id: groupMemberId(name), name: name, knowsRoles: true),
        role,
      );
    }
    await home.showDevicesFor(entry.id);
  }
}

// No frame: loads AddToBoxPage, which is framed
// Surface: moreShare
class _AddRoute extends StatefulWidget {
  const _AddRoute({required this.flow, required this.entry});

  final AddToBoxFlow flow;
  final VaultEntry entry;

  @override
  State<_AddRoute> createState() => _AddRouteState();
}

class _AddRouteState extends State<_AddRoute> {
  var _version = 0;
  var _loaded = false;
  var _busy = false;

  /// One action at a time, then the box is read again.
  Future<void> _run(String doing, Future<void> Function() act) async {
    if (_busy) return;
    _busy = true;
    await guarded(context, doing, () async {
      await act();
      return null;
    });
    _busy = false;
    if (mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final flow = widget.flow, entry = widget.entry;
    final word = isDesktopTarget(Theme.of(context).platform)
        ? 'computer'
        : 'phone';
    return Scaffold(
      // The page has its own bar; this one is for loading and a failed load.
      appBar: _loaded ? null : AppBar(title: Text(entry.name)),
      body: LoadView<AddChoices>(
        doing: 'show ${entry.name}',
        reloadOn: _version,
        load: () async {
          final choices = await flow._choices(entry, word);
          if (mounted && !_loaded) setState(() => _loaded = true);
          return choices;
        },
        builder: (context, choices) => AddToBoxPage(
          choices: choices,
          onDevice: (device) => unawaited(
            _run('offer the box', () => flow._giveDevice(entry, device)),
          ),
          onNewDevice: () =>
              unawaited(_run('add a device', () => flow._newDevice(entry))),
          onPerson: (person, role) => unawaited(
            _run('add a person', () => flow._addKnown(entry, person, role)),
          ),
          onNewPerson: (role) =>
              unawaited(_run('add a person', () => flow._addNew(entry, role))),
        ),
      ),
    );
  }
}
