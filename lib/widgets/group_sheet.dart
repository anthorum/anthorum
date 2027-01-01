// Surface: vaultsGroupSpace
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show GroupCopy, GroupSpace;

/// Asks before the vault [name] gets its first person; the name this person
/// has for the others, or null when the question was left.
Future<String?> askAddPerson(BuildContext context, String name, {int? pages}) =>
    // Frame: add_person_dialog
    showDialog<String>(
      context: context,
      builder: (_) => AddPersonDialog(name: name, pages: pages),
    );

// Frame: add_person_dialog
/// The one question before a box of one's own is shared: how many pages the
/// person will get, and the name they will see. Pops that name.
class AddPersonDialog extends StatefulWidget {
  const AddPersonDialog({super.key, required this.name, this.pages});

  final String name;

  /// Null while the pages are not counted yet.
  final int? pages;

  @override
  State<AddPersonDialog> createState() => _AddPersonDialogState();
}

class _AddPersonDialogState extends State<AddPersonDialog> {
  final _you = TextEditingController();

  @override
  void dispose() {
    _you.dispose();
    super.dispose();
  }

  void _add() {
    final you = _you.text.trim();
    if (you.isNotEmpty) Navigator.pop(context, you);
  }

  @override
  Widget build(BuildContext context) {
    final what = switch (widget.pages) {
      null || 0 => 'all its pages',
      1 => 'its 1 page',
      final n => 'all its $n pages',
    };
    return AlertDialog(
      scrollable: true,
      title: Text('Add a person to ${widget.name}?'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: kSpace12,
          children: [
            Text(
              'They get $what and later changes. The box stays the same box.',
            ),
            TextField(
              controller: _you,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Your name, shown to them',
                border: kFieldBorder,
              ),
              onSubmitted: (_) => _add(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ListenableBuilder(
          listenable: _you,
          builder: (context, _) => FilledButton(
            onPressed: _you.text.trim().isEmpty ? null : _add,
            child: const Text('Add a person'),
          ),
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
  /// Without a [connected] device there is nobody the app can tell. With
  /// [filesStay] the copy cannot go to Recently deleted: it leaves the list and
  /// its files stay in the person's folder.
  factory GroupEndDialog.before(
    GroupSpace space, {
    required bool forEveryone,
    bool connected = true,
    bool filesStay = false,
  }) {
    final copy = filesStay
        ? 'leaves the list on this device; the files stay in their folder.'
        : 'stays in Recently deleted for 30 days.';
    return forEveryone
        ? GroupEndDialog(
            title: 'Delete “${space.name}” for everyone?',
            text: connected
                ? 'The others are told that it has ended and can remove their '
                      'copy. Yours $copy'
                : 'No other device is connected, so tell the others yourself: '
                      'they keep their copy. Yours $copy',
            remove: 'Delete for everyone',
          )
        : GroupEndDialog(
            title: 'Leave “${space.name}”?',
            text: connected
                ? 'The others see that you left and keep the box. Your copy '
                      '$copy'
                : 'No other device is connected, so tell the others yourself. '
                      'Your copy $copy',
            remove: 'Leave',
          );
  }

  /// When [space] is opened after it ended or after [me] left. [waiting] names
  /// the devices that have not heard yet that the owner ended it.
  factory GroupEndDialog.after(
    GroupSpace space, {
    required String? me,
    List<String> waiting = const [],
    bool filesStay = false,
  }) {
    final removing = filesStay
        ? ' Removing takes it off the list; the files stay in their folder.'
        : '';
    if (!space.ended) {
      return GroupEndDialog(
        title: 'You left “${space.name}”',
        text: 'Changes the others make may not reach you.$removing',
        remove: 'Remove from this device',
        joinAgain: true,
      );
    }
    final owner = space.member(space.ownerId ?? '');
    return GroupEndDialog(
      title: '“${space.name}” has ended',
      text:
          (owner?.id != me
              ? '${owner?.name ?? 'Its owner'} deleted it for everyone. You '
                    'can keep your copy or remove it.'
              : waiting.isEmpty
              ? 'Everyone has heard it. You can remove your copy.'
              : 'You deleted it for everyone. ${waiting.join(' and ')} '
                    '${waiting.length == 1 ? 'has' : 'have'} not heard it yet: '
                    'keep your copy until then.') +
          removing,
      remove: 'Remove from this device',
    );
  }

  final String title, text, remove, keep;
  final bool joinAgain;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text),
          if (joinAgain)
            TextButton(
              onPressed: () => Navigator.pop(context, GroupEndAnswer.joinAgain),
              child: const Text('Join again'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(keep)),
      FilledButton(
        onPressed: () => Navigator.pop(context, GroupEndAnswer.remove),
        child: Text(remove),
      ),
    ],
  );
}
