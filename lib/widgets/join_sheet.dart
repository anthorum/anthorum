// Surface: vaultsGroupSpace
import 'package:anthorum_core/anthorum_core.dart' show GroupMember;
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

import '../group_spaces.dart' show groupMemberNamed;

/// Asks who joins the shared vault [space]; null when the question was left.
Future<GroupMember?> askWhoJoins(
  BuildContext context,
  String space,
  List<GroupMember> people,
) => showAppSheet<GroupMember>(
  context,
  isScrollControlled: true,
  builder: (_) => JoinSheet(space: space, people: people),
);

// Frame: join_sheet
/// Joining a shared vault: type your name, or tap it when you are in the
/// vault already with another device. Pops the [GroupMember].
class JoinSheet extends StatefulWidget {
  const JoinSheet({super.key, required this.space, required this.people});

  final String space;
  final List<GroupMember> people;

  @override
  State<JoinSheet> createState() => _JoinSheetState();
}

class _JoinSheetState extends State<JoinSheet> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _join() {
    final me = groupMemberNamed(_name.text, widget.people);
    if (me != null) Navigator.pop(context, me);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Join ${widget.space}',
    children: [
      TextField(
        controller: _name,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(
          labelText: 'Your name, shown to the others',
          border: kFieldBorder,
        ),
        onSubmitted: (_) => _join(),
      ),
      const SizedBox(height: kSpace12),
      ListenableBuilder(
        listenable: _name,
        builder: (context, _) => FilledButton(
          onPressed: _name.text.trim().isEmpty ? null : _join,
          child: const Text('Join'),
        ),
      ),
      if (widget.people.isNotEmpty)
        AppSection(
          title: 'Already in it with another device?',
          children: [
            for (final person in widget.people)
              AppTile(
                icon: Icons.person_outline,
                title: person.name,
                onTap: () => Navigator.pop(context, person),
              ),
          ],
        ),
    ],
  );
}
