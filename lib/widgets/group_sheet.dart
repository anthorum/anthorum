import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show GroupCopy, GroupSpace;

import 'ds/app_section.dart';
import 'ds/app_sheet.dart';
import 'ds/app_tile.dart';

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
    required this.onSend,
    required this.onInvite,
    required this.onCopy,
  });

  final GroupSpace space;

  /// This device's member id.
  final String? me;

  /// Changes not sent yet.
  final int pending;
  final List<GroupCopy> copies;
  final VoidCallback onSend, onInvite;
  final ValueChanged<GroupCopy> onCopy;

  static const _transportNames = {
    'p2p': 'P2P',
    'file': 'File',
    'nextcloud': 'Nextcloud',
    'github': 'GitHub',
  };

  static String transports(List<String> list) =>
      list.map((t) => _transportNames[t] ?? t).join(', ');

  static String changes(int n) => switch (n) {
    0 => 'Nothing new to send',
    1 => '1 change, as a file for the group',
    _ => '$n changes, as a file for the group',
  };

  String _member(String id) {
    for (final m in space.members) {
      if (m.id == id) return m.name;
    }
    return id;
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: space.name,
    subtitle: [
      space.members.length == 1
          ? '1 member'
          : '${space.members.length} members',
      'group space',
    ].join(' · '),
    children: [
      AppTile(
        icon: Icons.upload_file_outlined,
        title: 'Send changes',
        subtitle: changes(pending),
        enabled: pending > 0,
        onTap: pending > 0 ? onSend : null,
      ),
      AppTile(
        icon: Icons.person_add_alt,
        title: 'Invite',
        subtitle: 'The whole space, as a file for a new member',
        onTap: onInvite,
      ),
      AppSection(
        title: 'Members',
        children: [
          for (final m in space.members)
            AppTile(
              icon: Icons.person_outline,
              title: m.id == me ? '${m.name} (you)' : m.name,
              subtitle: transports(m.transports),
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
