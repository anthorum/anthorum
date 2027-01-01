// Feature: vaults
import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupSpace,
        groupDeviceId,
        groupMemberId,
        joinMembers,
        readGroupMe,
        readGroupSpace,
        setGroupRole,
        writeGroupMe;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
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
import '../widgets/person_sheet.dart';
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

/// Each person of [found], the members of several boxes, once. The id is made
/// from the name, so two people can have the same one: entries are one person
/// only when they share a device or one of them names none.
List<GroupMember> onePerPerson(Iterable<GroupMember> found) {
  final people = <GroupMember>[];
  for (final person in found) {
    final same = people.where(
      (p) =>
          p.id == person.id &&
          (p.devices.isEmpty ||
              person.devices.isEmpty ||
              p.devices.keys.any(person.devices.containsKey)),
    );
    // Without a device it could be any of them.
    final one = person.devices.isEmpty ? same.take(1).toList() : same.toList();
    if (one.isEmpty) {
      people.add(person);
      continue;
    }
    people[people.indexOf(one.first)] = person.copyWith(
      devices: {for (final p in one) ...p.devices, ...person.devices},
    );
    one.skip(1).forEach(people.remove);
  }
  return people;
}

/// A box that is shared now, and who this person is in it.
typedef _Shared = ({VaultStorage storage, GroupSpace space, String me});

/// Adds a device or a person to any box. The open box stays the open one.
class AddToBoxFlow extends HomeFlow<AddToBoxHost> {
  AddToBoxFlow(super.home);

  /// The Add page of [entry]; returns when it is closed.
  Future<void> show(VaultEntry entry) async {
    if (vaultRegistry == null || !context.mounted || !_there(entry)) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _AddRoute(flow: this, entry: entry),
      ),
    );
  }

  /// A closed box is written to without opening it: never into a folder that
  /// is not there. Says so when it is not.
  bool _there(VaultEntry entry) {
    if (entry.storageKind == 'android-tree' ||
        Directory(entry.path).existsSync()) {
      return true;
    }
    showSnack(context, '${entry.name} did not open: its folder is not there.');
    return false;
  }

  /// The sheet of the person at [id] on the list of [entry]: their right,
  /// which only the owner changes. The box stays open or closed as it is.
  Future<void> showPerson(VaultEntry entry, String id) async {
    if (!context.mounted || !_there(entry)) return;
    await guarded(context, 'change what they can do', () async {
      final storage = _storage(entry);
      final space = await readGroupSpace(storage);
      final person = space?.member(id);
      if (space == null || person == null || person.left) return null;
      final me = await readGroupMe(storage);
      if (!context.mounted) return null;
      final right = BoxRight.of(space, id);
      final chosen = await showAppSheet<BoxRight>(
        context,
        builder: (_) => PersonSheet(
          name: person.name,
          right: right,
          mine: me != null && me == space.ownerId,
          rolesOn: space.rolesOn,
        ),
      );
      if (chosen == null || chosen == right) return null;
      await _setRight(storage, id, chosen);
      await _changed(entry);
      return null;
    });
  }

  Future<void> _setRight(VaultStorage storage, String id, BoxRight right) =>
      setGroupRole(
        storage,
        id,
        right.role,
        comments: right == BoxRight.comment,
        now: DateTime.now(),
      );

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

    // Who is in another box of mine and not in this one.
    final here = {for (final p in box.others) p.id};
    final known = onePerPerson([
      for (final other in facts)
        for (final person in other.others)
          if (!here.contains(person.id)) person,
    ]);
    return AddChoices(
      name: entry.name,
      where: box.line(word),
      keeper: shown.keeper,
      fromShare: shown.sharedFrom != null,
      roles:
          box.group == null ||
          box.group!.ownerId == box.me && box.group!.rolesOn,
      devices: [
        for (final device in data.devices)
          if (device.owner == null && canGive(device)) device,
      ],
      people: [
        for (final person in known)
          KnownPerson(
            member: GroupMember(
              id: person.id,
              name: person.name,
              knowsRoles: true,
              devices: person.devices,
            ),
            nodeIds: [
              for (final device in data.devices)
                if (person.devices.containsKey(groupDeviceId(device.nodeId)) &&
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

  /// The place of [id] on the list of [box]: someone with my own name is still
  /// another person.
  static String _placeOf(String id, _Shared box) => id == box.me ? '$id-2' : id;

  /// Puts [person] on the list of the box, to edit, comment or only read.
  Future<void> _list(
    VaultEntry entry,
    _Shared box,
    GroupMember person,
    BoxRight right,
  ) async {
    final member = GroupMember(
      id: _placeOf(person.id, box),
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
      await _setRight(box.storage, member.id, right);
    }
    await _changed(entry);
  }

  /// Offers the box to the person's devices; without one that took it, the
  /// invitation goes as a file.
  Future<void> _addKnown(
    VaultEntry entry,
    KnownPerson person,
    BoxRight right,
  ) async {
    final box = await _shared(entry);
    if (box == null) return;
    await _list(entry, box, person.member, right);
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

  Future<void> _addNew(VaultEntry entry, BoxRight right) async {
    final box = await _shared(entry);
    if (box == null) return;
    // Who does not edit has to be on the list before they join.
    if (right != BoxRight.edit && box.space.ownerId == box.me) {
      final name = await home.askText('Their name');
      if (name == null || name.isEmpty) return;
      final id = groupMemberId(name);
      final taken = box.space.member(_placeOf(id, box));
      if (taken != null && !taken.left) {
        if (context.mounted) {
          showSnack(
            context,
            '${taken.name} is in this box already. Use another name for '
            'someone new.',
          );
        }
        return;
      }
      await _list(
        entry,
        box,
        GroupMember(id: id, name: name, knowsRoles: true),
        right,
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
          onPerson: (person, right) => unawaited(
            _run('add a person', () => flow._addKnown(entry, person, right)),
          ),
          onNewPerson: (right) =>
              unawaited(_run('add a person', () => flow._addNew(entry, right))),
        ),
      ),
    );
  }
}
