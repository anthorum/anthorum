// Surface: vaultsGroupSpace
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show GroupCopy, GroupSpace;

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
