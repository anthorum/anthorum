// Surface: vaultsGroupSpace
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupCopy, GroupMember, GroupSpace;

import 'package:anthorum_ui/date_format.dart' show syncAgo;
import '../group_spaces.dart' show GroupFile;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';

// Frame: group_sheet
/// Shares in a group space (GW.1b): send your changes as a file, invite a
/// new member, the members and how each one syncs, and the keep-both
/// copies waiting for a choice (tap one to keep yours or take theirs).
class GroupSheet extends StatelessWidget {
  const GroupSheet({
    super.key,
    required this.space,
    required this.me,
    required this.pending,
    required this.copies,
    this.sentBefore = false,
    this.connected = 0,
    this.seen = const {},
    this.deviceSeen = const {},
    required this.onSend,
    required this.onCopy,
  });

  final GroupSpace space;

  /// This device's member id.
  final String? me;

  /// Changes not sent yet.
  final int pending;
  final List<GroupCopy> copies;

  /// Whether there are last changes to send again.
  final bool sentBefore;

  /// Devices connected to this vault: their changes need no file.
  final int connected;

  /// When the last file from each member was made, by member id.
  final Map<String, DateTime> seen;

  /// When this device last synced with each connected one, by [groupDeviceId].
  final Map<String, DateTime> deviceSeen;
  final ValueChanged<GroupFile> onSend;
  final ValueChanged<GroupCopy> onCopy;

  /// What the line under [person] says: owner, their devices, and when this
  /// device last had changes from them.
  String about(GroupMember person) {
    final names = person.devices.values.toList();
    final times = [
      ?seen[person.id],
      for (final id in person.devices.keys) ?deviceSeen[id],
    ]..sort();
    return [
      if (person.id == space.ownerId) 'Owner',
      if (names.length > 1)
        '${names.length} devices'
      else if (names.length == 1)
        names.single,
      if (person.id != me)
        times.isEmpty ? 'not seen yet' : 'seen ${syncAgo(times.last)}',
    ].join(' · ');
  }

  static String changes(int n, {bool connected = false}) {
    final whom = connected ? 'who is not connected' : 'the others';
    return switch (n) {
      0 => 'Nothing new to send',
      1 => '1 change, as a file for $whom',
      _ => '$n changes, as a file for $whom',
    };
  }

  String _member(String id) {
    for (final m in space.members) {
      if (m.id == id) return m.name;
    }
    return id;
  }

  @override
  Widget build(BuildContext context) {
    return AppSheet(
      title: space.name,
      subtitle: [
        space.members.length == 1
            ? '1 person'
            : '${space.members.length} people',
        'shared vault',
      ].join(' · '),
      children: [
        AppTile(
          icon: connected > 0 ? AppIcons.sync : AppIcons.edit,
          title: 'Everyone here can edit',
          subtitle: connected > 0
              ? 'Connected devices update by themselves'
              : 'Connect a device with Share, or send a file',
        ),
        AppTile(
          icon: Icons.upload_file_outlined,
          title: 'Send changes',
          subtitle: changes(pending, connected: connected > 0),
          enabled: pending > 0,
          onTap: pending > 0 ? () => onSend(GroupFile.changes) : null,
        ),
        if (sentBefore && connected == 0)
          AppTile(
            icon: Icons.history,
            title: 'Send last changes again',
            subtitle: 'The same file, for someone who did not get it',
            onTap: () => onSend(GroupFile.lastChanges),
          ),
        AppTile(
          icon: Icons.person_add_alt,
          title: 'Send invitation',
          subtitle: 'Everything here, as a file for a new person',
          onTap: () => onSend(GroupFile.invite),
        ),
        AppSection(
          title: 'People',
          children: [
            for (final m in space.members)
              AppTile(
                icon: Icons.person_outline,
                title: m.id == me ? '${m.name} (you)' : m.name,
                subtitle: switch (about(m)) {
                  '' => null,
                  final line => line,
                },
              ),
          ],
        ),
        if (copies.isNotEmpty)
          AppSection(
            title: 'Kept both',
            children: [
              for (final c in copies)
                AppTile(
                  icon: Icons.call_split,
                  title: c.of.split('/').last,
                  subtitle: 'Also changed by ${_member(c.from)}',
                  onTap: () => onCopy(c),
                ),
            ],
          ),
      ],
    );
  }
}

/// Keep mine (false) or take theirs (true) for a keep-both [copy]; null when
/// the question is left open.
Future<bool?> askGroupCopy(BuildContext context, GroupCopy copy) =>
    showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy.of.split('/').last),
        content: const Text(
          'Both of you changed this file. Keep your version, or take theirs?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep mine'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Take theirs'),
          ),
        ],
      ),
    );
