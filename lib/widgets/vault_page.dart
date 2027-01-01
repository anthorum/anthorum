// Feature: vaults
// Surface: moreVaults
import 'package:anthorum_core/anthorum_core.dart'
    show GroupCopy, GroupMember, groupDeviceId;
import 'package:anthorum_ui/date_format.dart' show syncAgo;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

import '../group_spaces.dart' show GroupFile;
import '../p2p/peer_entry.dart';
import '../vault_facts.dart';
import 'vaults_sheet.dart' show friendlyVaultPath;

/// What a person can do on a vault's page. Null hides the row.
class VaultPageActions {
  const VaultPageActions({
    this.open,
    this.share,
    this.addDevice,
    this.openDevice,
    this.backup,
    this.syncDetails,
    this.moveToAppStorage,
    this.disconnect,
    this.remove,
    this.openPerson,
    this.sendFile,
    this.settleCopy,
    this.sendPages,
  });

  final VoidCallback? open, share, addDevice, backup, syncDetails;

  /// Sends some pages, or updates a vault that someone shared to read.
  final VoidCallback? sendPages;
  final VoidCallback? moveToAppStorage, disconnect;

  /// Leaves a shared vault, deletes it for everyone or deletes the own one.
  final VoidCallback? remove;
  final ValueChanged<PeerEntry>? openDevice;
  final ValueChanged<GroupMember>? openPerson;
  final ValueChanged<GroupFile>? sendFile;
  final ValueChanged<GroupCopy>? settleCopy;
}

// Frame: vault_page, vault_page_shared
/// Everything about one vault in one place: its people, the devices it is on,
/// its backup, and leaving or deleting it.
class VaultPage extends StatelessWidget {
  const VaultPage({
    super.key,
    required this.facts,
    required this.isOpen,
    required this.device,
    required this.status,
    required this.backupLine,
    required this.actions,
    this.seen = const {},
    this.pending = 0,
    this.sentBefore = false,
    this.copies = const [],
  });

  final VaultFacts facts;
  final bool isOpen;

  /// What this device is called: phone or computer.
  final String device;

  /// How its sync stands, in one line.
  final String status;
  final String backupLine;
  final VaultPageActions actions;

  /// When the last file from each person was made, by member id.
  final Map<String, DateTime> seen;

  /// Changes that someone without a connected device did not get yet.
  final int pending;

  /// Whether there are last changes to send again.
  final bool sentBefore;

  /// Pages two people changed, kept twice until someone chooses.
  final List<GroupCopy> copies;

  bool get _mine =>
      facts.group != null &&
      facts.me != null &&
      facts.me == facts.group!.ownerId;
  bool get _readsOnly => facts.group?.readsOnly(facts.me) ?? false;
  bool get _comments => facts.group?.commentsOnly(facts.me) ?? false;

  /// The line under [person]: their part, their devices and when this device
  /// last had something from them.
  String? _about(GroupMember person) {
    if (person.left) return 'Left';
    final group = facts.group!;
    final names = person.devices.values.toList();
    final times = [
      ?seen[person.id],
      for (final peer in facts.entry.peers)
        if (person.devices.containsKey(groupDeviceId(peer.nodeId)))
          ?peer.lastSyncAt,
    ]..sort();
    final line = [
      if (person.id == group.ownerId)
        'Owner'
      else if (group.commentsOnly(person.id))
        'Can comment'
      else if (group.readsOnly(person.id))
        'Can only read'
      else
        'Can edit',
      if (person.id != facts.me) ...[
        if (names.length > 1) '${names.length} devices' else ...names,
        times.isEmpty ? 'not seen yet' : 'seen ${syncAgo(times.last)}',
      ],
    ].join(' · ');
    return line;
  }

  Widget _person(GroupMember person) {
    final open = person.left ? null : actions.openPerson;
    return AppTile(
      icon: Icons.person_outline,
      title: person.id == facts.me ? '${person.name} (you)' : person.name,
      subtitle: _about(person),
      chevron: open != null,
      onTap: open == null ? null : () => open(person),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final group = facts.group, share = facts.share;
    final alone = facts.alone;
    final connected = {
      for (final peer in facts.entry.peers) groupDeviceId(peer.nodeId),
    };
    // Someone gets the changes as a file: no device of theirs is connected.
    // Comments never go over a direct sync: they always go as a file.
    final byFile =
        _comments ||
        facts.others.any(
          (person) => !person.devices.keys.any(connected.contains),
        );
    final sends = byFile && (!_readsOnly || _comments);
    return Scaffold(
      appBar: AppBar(title: Text(facts.entry.name)),
      body: ListView(
        padding: const EdgeInsets.all(kSpace8),
        children: [
          Padding(
            padding: const EdgeInsets.all(kSpace8),
            child: Row(
              spacing: kSpace12,
              children: [
                Expanded(child: Text(status, style: theme.textTheme.bodyLarge)),
                if (!isOpen && actions.open != null)
                  FilledButton(
                    onPressed: actions.open,
                    child: const Text('Open'),
                  ),
              ],
            ),
          ),
          AppSection(
            title: 'People',
            divider: false,
            children: [
              if (_readsOnly)
                AppTile(
                  icon: AppIcons.edit,
                  title: _comments
                      ? 'You can comment on this box'
                      : 'You can read this box',
                  subtitle: 'You can’t change its pages',
                ),
              if (share != null)
                AppTile(
                  icon: Icons.person_outline,
                  title: share.owner.isEmpty ? 'Someone else' : share.owner,
                  subtitle: 'Keeps this box. You can only read it',
                )
              else if (group == null || alone)
                const AppTile(icon: Icons.person_outline, title: 'Only you')
              else
                for (final person in [
                  ...group.people,
                  ...group.members.where((m) => m.left),
                ])
                  _person(person),
              if (actions.share != null && !_readsOnly && share == null)
                AppTile(
                  icon: Icons.person_add_alt,
                  title: alone ? 'Add a person' : 'Share with someone',
                  onTap: actions.share,
                ),
              if (actions.sendPages != null && group == null)
                // Surface: shares
                AppTile(
                  icon: Icons.share_outlined,
                  title: share == null
                      ? 'Send some pages'
                      : 'Updates and sending back',
                  subtitle: share == null
                      ? 'To family or a class'
                      : 'Get the newest, or send something back',
                  onTap: actions.sendPages,
                ),
              if (sends && pending > 0)
                AppTile(
                  icon: Icons.upload_file_outlined,
                  title: 'Send changes',
                  subtitle:
                      '${pending == 1 ? '1 change' : '$pending changes'}, as '
                      'a file for ${_comments ? 'those who edit' : 'who is not connected'}',
                  onTap: () => actions.sendFile?.call(GroupFile.changes),
                ),
              if (sends && sentBefore)
                AppTile(
                  icon: Icons.history,
                  title: 'Send last changes again',
                  subtitle: 'The same file, for someone who did not get it',
                  onTap: () => actions.sendFile?.call(GroupFile.lastChanges),
                ),
            ],
          ),
          if (copies.isNotEmpty)
            AppSection(
              title: 'Kept both',
              children: [
                for (final copy in copies)
                  AppTile(
                    icon: Icons.call_split,
                    title: copy.of.split('/').last,
                    subtitle:
                        'Also changed by '
                        '${group?.member(copy.from)?.name ?? copy.from}',
                    onTap: () => actions.settleCopy?.call(copy),
                  ),
              ],
            ),
          AppSection(
            title: 'My devices',
            children: [
              AppTile(
                icon: AppIcons.syncManaged,
                title: 'This $device',
                // Two vaults can have one name: the folder tells them apart.
                subtitle: facts.entry.storageKind == 'app-local'
                    ? 'Kept here'
                    : friendlyVaultPath(
                        facts.entry.treeUri ?? facts.entry.path,
                      ),
              ),
              for (final peer in facts.myDevices)
                AppTile(
                  icon: AppIcons.syncManaged,
                  title: peer.name,
                  subtitle: switch (peer.lastSyncAt) {
                    null => 'Not synced yet',
                    final at => 'Last seen ${syncAgo(at)}',
                  },
                  chevron: actions.openDevice != null,
                  onTap: actions.openDevice == null
                      ? null
                      : () => actions.openDevice!(peer),
                ),
              if (actions.addDevice != null)
                AppTile(
                  icon: Icons.add,
                  title: 'Add a device',
                  onTap: actions.addDevice,
                ),
            ],
          ),
          AppSection(
            title: 'This box',
            children: [
              if (actions.backup != null)
                AppTile(
                  icon: Icons.backup_outlined,
                  title: 'Backup',
                  subtitle: backupLine,
                  chevron: true,
                  onTap: actions.backup,
                ),
              if (actions.syncDetails != null)
                AppTile(
                  icon: AppIcons.sync,
                  title: 'Files and sync',
                  subtitle: 'Sync now, pause, older versions',
                  chevron: true,
                  onTap: actions.syncDetails,
                ),
              if (actions.moveToAppStorage != null)
                AppTile(
                  icon: Icons.drive_file_move_outlined,
                  title: 'Move to app storage',
                  onTap: actions.moveToAppStorage,
                ),
              if (actions.disconnect != null)
                AppTile(
                  icon: Icons.link_off,
                  title: 'Take off this list',
                  subtitle: 'The files stay on this $device',
                  onTap: actions.disconnect,
                ),
              if (actions.remove != null)
                AppTile(
                  icon: !alone && group != null && !_mine && facts.me != null
                      ? Icons.logout
                      : AppIcons.delete,
                  title: alone || group == null || facts.me == null
                      ? 'Delete…'
                      : _mine
                      ? 'Delete for everyone…'
                      : 'Leave…',
                  onTap: actions.remove,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
