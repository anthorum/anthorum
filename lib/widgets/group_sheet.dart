// Surface: vaultsGroupSpace
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupCopy, GroupMember, GroupRole, GroupSpace;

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
    this.connectedDevices = const {},
    this.seen = const {},
    this.deviceSeen = const {},
    required this.onSend,
    required this.onCopy,
    required this.onEnd,
    this.onRole,
  });

  final GroupSpace space;

  /// This device's member id.
  final String? me;

  /// Changes not sent yet.
  final int pending;
  final List<GroupCopy> copies;

  /// Whether there are last changes to send again.
  final bool sentBefore;

  /// The devices connected to this vault, by [groupDeviceId]: their changes
  /// need no file.
  final Set<String> connectedDevices;

  int get connected => connectedDevices.length;

  /// When the last file from each member was made, by member id.
  final Map<String, DateTime> seen;

  /// When this device last synced with each connected one, by [groupDeviceId].
  final Map<String, DateTime> deviceSeen;
  final ValueChanged<GroupFile> onSend;
  final ValueChanged<GroupCopy> onCopy;

  /// Leaves the vault, or ends it for everyone when it is this person's own.
  final VoidCallback onEnd;

  /// The owner lets a person edit or only read.
  final void Function(GroupMember person, GroupRole role)? onRole;

  bool get _mine => me != null && me == space.ownerId;

  /// Who may edit, and what that means for this person.
  (String, String) get _editors {
    final connect = connected > 0
        ? 'Connected devices update by themselves'
        : 'Connect a device with Share, or send a file';
    if (space.readsOnly(me)) {
      return (
        'You can read this vault',
        'What you change stays on this device',
      );
    }
    final readers = space.people.where((m) => space.readsOnly(m.id)).length;
    if (readers > 0) {
      return (
        '${space.people.length - readers} can edit, $readers can only read',
        connect,
      );
    }
    return (
      'Everyone here can edit',
      _mine && space.people.length > 1 && !space.rolesOn
          ? 'You can choose who edits once everyone has the newest app'
          : connect,
    );
  }

  /// What the line under [person] says: owner, their devices, and when this
  /// device last had changes from them.
  String about(GroupMember person) {
    if (person.left) return 'Left';
    final names = person.devices.values.toList();
    final times = [
      ?seen[person.id],
      for (final id in person.devices.keys) ?deviceSeen[id],
    ]..sort();
    return [
      if (person.id == space.ownerId) 'Owner',
      if (space.readsOnly(person.id)) 'Can only read',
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

  /// Someone gets the changes as a file: no device of theirs is connected here.
  bool get _byFile =>
      connected == 0 ||
      space.people.any(
        (m) => m.id != me && !m.devices.keys.any(connectedDevices.contains),
      );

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
        space.people.length == 1 ? '1 person' : '${space.people.length} people',
        'shared vault',
      ].join(' · '),
      children: [
        AppTile(
          icon: connected > 0 ? AppIcons.sync : AppIcons.edit,
          title: _editors.$1,
          subtitle: _editors.$2,
        ),
        if (_byFile && !space.readsOnly(me))
          AppTile(
            icon: Icons.upload_file_outlined,
            title: 'Send changes',
            subtitle: changes(pending, connected: connected > 0),
            enabled: pending > 0,
            onTap: pending > 0 ? () => onSend(GroupFile.changes) : null,
          ),
        if (sentBefore && _byFile && !space.readsOnly(me))
          AppTile(
            icon: Icons.history,
            title: 'Send last changes again',
            subtitle: 'The same file, for someone who did not get it',
            onTap: () => onSend(GroupFile.lastChanges),
          ),
        // The new person's app takes no page from someone who only reads.
        if (!space.readsOnly(me))
          AppTile(
            icon: Icons.person_add_alt,
            title: 'Send invitation',
            subtitle: 'Everything here, as a file for a new person',
            onTap: () => onSend(GroupFile.invite),
          ),
        AppSection(
          title: 'People',
          children: [
            for (final m in [
              ...space.people,
              ...space.members.where((m) => m.left),
            ])
              AppTile(
                icon: Icons.person_outline,
                title: m.id == me ? '${m.name} (you)' : m.name,
                subtitle: switch (about(m)) {
                  '' => null,
                  final line => line,
                },
                trailing: _mine && space.rolesOn && !m.left && m.id != me
                    ? Semantics(
                        label: '${m.name} can edit',
                        child: Switch(
                          value: !space.readsOnly(m.id),
                          onChanged: (edits) => onRole?.call(
                            m,
                            edits ? GroupRole.edit : GroupRole.read,
                          ),
                        ),
                      )
                    : null,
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
        if (me == space.ownerId)
          AppTile(
            icon: AppIcons.delete,
            title: 'Delete for everyone…',
            onTap: onEnd,
          )
        else if (me != null)
          AppTile(icon: Icons.logout, title: 'Leave…', onTap: onEnd),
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

/// What a person answers when a shared vault is over for them.
enum GroupEndAnswer { remove, joinAgain }

Future<GroupEndAnswer?> askGroupEnd(
  BuildContext context,
  GroupEndDialog question,
) =>
    // Frame: group_end_dialog
    showDialog<GroupEndAnswer>(context: context, builder: (_) => question);

// Frame: group_end_dialog
/// A shared vault is over on this device: before leaving it or deleting it for
/// everyone, and when it is opened after that. Pops a [GroupEndAnswer], or null
/// to keep it as it is.
class GroupEndDialog extends StatelessWidget {
  const GroupEndDialog({
    super.key,
    required this.title,
    required this.text,
    required this.remove,
    this.keep = 'Keep it',
    this.joinAgain = false,
  });

  /// Before [space] ends: this person leaves, or [forEveryone] deletes it.
  /// Without a [connected] device there is nobody the app can tell.
  factory GroupEndDialog.before(
    GroupSpace space, {
    required bool forEveryone,
    bool connected = true,
  }) => forEveryone
      ? GroupEndDialog(
          title: 'Delete “${space.name}” for everyone?',
          text: connected
              ? 'The others are told that it has ended and can remove their '
                    'copy. Yours stays in Recently deleted for 30 days.'
              : 'No other device is connected, so tell the others yourself: '
                    'they keep their copy. Yours stays in Recently deleted '
                    'for 30 days.',
          remove: 'Delete for everyone',
        )
      : GroupEndDialog(
          title: 'Leave “${space.name}”?',
          text: connected
              ? 'The others see that you left and keep the vault. Your copy '
                    'stays in Recently deleted for 30 days.'
              : 'No other device is connected, so tell the others yourself. '
                    'Your copy stays in Recently deleted for 30 days.',
          remove: 'Leave',
        );

  /// When [space] is opened after it ended or after [me] left. [waiting] names
  /// the devices that have not heard yet that the owner ended it.
  factory GroupEndDialog.after(
    GroupSpace space, {
    required String? me,
    List<String> waiting = const [],
  }) {
    if (!space.ended) {
      return GroupEndDialog(
        title: 'You left “${space.name}”',
        text: 'Changes the others make may not reach you.',
        remove: 'Remove from this device',
        joinAgain: true,
      );
    }
    final owner = space.member(space.ownerId ?? '');
    return GroupEndDialog(
      title: '“${space.name}” has ended',
      text: owner?.id != me
          ? '${owner?.name ?? 'Its owner'} deleted it for everyone. You can '
                'keep your copy or remove it.'
          : waiting.isEmpty
          ? 'Everyone has heard it. You can remove your copy.'
          : 'You deleted it for everyone. ${waiting.join(' and ')} '
                '${waiting.length == 1 ? 'has' : 'have'} not heard it yet: '
                'keep your copy until then.',
      remove: 'Remove from this device',
    );
  }

  final String title, text, remove, keep;
  final bool joinAgain;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: SingleChildScrollView(child: Text(text)),
    actions: [
      TextButton(
        onPressed: () =>
            Navigator.pop(context, joinAgain ? GroupEndAnswer.joinAgain : null),
        child: Text(joinAgain ? 'Join again' : keep),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, GroupEndAnswer.remove),
        child: Text(remove),
      ),
    ],
  );
}
