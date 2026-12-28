import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

/// What [AiSetupShareSheet] returns: the pack name and the chosen server and
/// task ids.
typedef AiSetupChoice = ({
  String name,
  Set<String> connections,
  Set<String> tasks,
});

/// Plain names for the tasks an AI setup can carry (ai_pack.dart).
const aiSetupTaskNames = {
  'screenshots': 'Screenshots',
  'transcribe': 'Transcription',
  'translate': 'Translation',
  'articles': 'Articles',
  'enrich': 'Links',
  'phrases': 'Phrases',
};

// Frame: ai_setup_share_sheet
/// Settings > AI > Share as setup: picks the servers and tasks that go into
/// an AI setup pack (decision 0059). Keys never go: the note under the title
/// says so.
class AiSetupShareSheet extends StatefulWidget {
  const AiSetupShareSheet({
    super.key,
    required this.servers,
    required this.tasks,
    this.initialName = 'My AI setup',
  });

  /// (id, label, host) of each server in the vault's AI settings.
  final List<(String id, String label, String host)> servers;

  /// Task ids set in the vault's AI settings, in [aiSetupTaskNames] order.
  final List<String> tasks;
  final String initialName;

  @override
  State<AiSetupShareSheet> createState() => _AiSetupShareSheetState();
}

class _AiSetupShareSheetState extends State<AiSetupShareSheet> {
  late final _name = TextEditingController(text: widget.initialName);
  late final Set<String> _servers = {for (final s in widget.servers) s.$1};
  late final Set<String> _tasks = {...widget.tasks};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Share AI setup',
    subtitle: 'Servers and task choices as a pack. Keys stay here.',
    trailing: FilledButton(
      onPressed: _servers.isEmpty && _tasks.isEmpty
          ? null
          : () => Navigator.pop<AiSetupChoice>(context, (
              name: _name.text.trim().isEmpty
                  ? widget.initialName
                  : _name.text.trim(),
              connections: _servers,
              tasks: _tasks,
            )),
      child: const Text('Share'),
    ),
    children: [
      TextField(
        controller: _name,
        decoration: const InputDecoration(
          labelText: 'Name',
          border: kFieldBorder,
        ),
      ),
      if (widget.servers.isNotEmpty)
        AppSection(
          title: 'Servers',
          children: [
            for (final (id, label, host) in widget.servers)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(label.isEmpty ? id : label),
                subtitle: Text(host),
                value: _servers.contains(id),
                onChanged: (on) => setState(
                  () => on == true ? _servers.add(id) : _servers.remove(id),
                ),
              ),
          ],
        ),
      if (widget.tasks.isNotEmpty)
        AppSection(
          title: 'Tasks',
          children: [
            for (final task in widget.tasks)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(aiSetupTaskNames[task] ?? task),
                value: _tasks.contains(task),
                onChanged: (on) => setState(
                  () => on == true ? _tasks.add(task) : _tasks.remove(task),
                ),
              ),
          ],
        ),
    ],
  );
}
