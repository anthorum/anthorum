// Feature: vaults
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, GroupSpace, ShareSpaceRecord, groupDeviceId;

import 'p2p/peer_entry.dart';
import 'sync_paths.dart' show isNextcloudManagedVault;
import 'vault_registry.dart';

/// Where one vault is and who has it: what its row and its page say.
class VaultFacts {
  const VaultFacts(this.entry, {this.group, this.me, this.share});

  final VaultEntry entry;

  /// The people of a shared vault; null for one person's own.
  final GroupSpace? group;

  /// This person's member id in [group].
  final String? me;

  /// Set when someone else keeps the vault and it is only read here.
  final ShareSpaceRecord? share;

  /// Whose device [peer] is, when it is another person's.
  GroupMember? _owner(PeerEntry peer) {
    final person = group?.personOf(groupDeviceId(peer.nodeId));
    return person?.id == me ? null : person;
  }

  /// My other devices that have this vault.
  List<PeerEntry> get myDevices => [
    for (final peer in entry.peers)
      if (_owner(peer) == null) peer,
  ];

  /// The other people in it, without who left.
  List<GroupMember> get others => [
    for (final person in group?.people ?? const <GroupMember>[])
      if (person.id != me) person,
  ];

  /// Nobody else in it, never or no longer: the box is only mine.
  bool get alone => others.isEmpty;

  /// The line under the vault's name: my devices, then the people.
  /// [device] is what this one is called: phone or computer.
  String line(String device) {
    final share = this.share;
    if (share != null) {
      return share.owner.isEmpty
          ? 'You can only read it'
          : 'From ${share.owner} · you can only read it';
    }
    final devices = [for (final peer in myDevices) peer.name];
    final people = [for (final person in others) person.name];
    final nextcloud =
        entry.cloud != null || isNextcloudManagedVault(Directory(entry.path));
    final where = switch (devices.length) {
      0 when people.isEmpty && !nextcloud => 'Only on this $device',
      0 => 'This $device',
      <= 2 => 'This $device, ${devices.join(', ')}',
      final n => 'This $device and $n others',
    };
    return [
      where,
      if (nextcloud) 'Nextcloud',
      if (people.isNotEmpty) 'with ${_names(people)}',
    ].join(' · ');
  }

  static String _names(List<String> names) => switch (names) {
    [final one] => one,
    [final one, final two] => '$one and $two',
    _ => '${names.first} and ${names.length - 1} others',
  };
}
