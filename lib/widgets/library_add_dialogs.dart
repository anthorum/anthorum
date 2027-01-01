import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/day_picker.dart';

/// Library > Articles > Save link: the text typed, or null.
Future<String?> askArticleLink(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => LibraryAddDialog(
    title: 'Save link',
    label: 'Link',
    hint: 'https://',
    action: 'Save',
    link: true,
    onSave: (context, text, _) => Navigator.pop(context, text),
  ),
);

/// Library > Tasks > New task: the text of the task, or null.
Future<String?> askNewTask(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => LibraryAddDialog(
    title: 'New task',
    label: 'Task',
    action: 'Add',
    onSave: (context, text, _) => Navigator.pop(context, text),
  ),
);

/// Library > Calendar > New event: its title and day, or null.
Future<({String title, DateTime day})?> askNewEvent(
  BuildContext context, {
  required DateTime day,
}) => showDialog<({String title, DateTime day})>(
  context: context,
  builder: (_) => LibraryAddDialog(
    title: 'New event',
    label: 'Title',
    action: 'Add',
    day: day,
    onSave: (context, text, day) =>
        Navigator.pop(context, (title: text, day: day!)),
  ),
);

// Frame: library_link_dialog, library_task_dialog, library_event_dialog
/// One line to fill in, and a day when [day] is given. The primary button
/// waits for text; a [link] must hold a web address.
class LibraryAddDialog extends StatefulWidget {
  const LibraryAddDialog({
    super.key,
    required this.title,
    required this.label,
    required this.action,
    required this.onSave,
    this.hint,
    this.link = false,
    this.day,
  });

  final String title;
  final String label;
  final String action;
  final String? hint;
  final bool link;
  final DateTime? day;
  final void Function(BuildContext, String text, DateTime? day) onSave;

  @override
  State<LibraryAddDialog> createState() => _LibraryAddDialogState();
}

class _LibraryAddDialogState extends State<LibraryAddDialog> {
  final _text = TextEditingController();
  late DateTime? _day = widget.day;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _ready {
    final text = _text.text.trim();
    if (!widget.link) return text.isNotEmpty;
    return RegExp(r'https?://[^\s<>/]+').hasMatch(text);
  }

  void _done() {
    if (!_ready) return;
    widget.onSave(context, _text.text.trim(), _day);
  }

  Future<void> _pickDay() async {
    final day = await pickDay(
      context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      initialDate: _day ?? DateTime.now(),
    );
    if (day != null && mounted) setState(() => _day = day);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('library-add-text'),
            controller: _text,
            autofocus: true,
            autocorrect: !widget.link,
            enableSuggestions: !widget.link,
            keyboardType: widget.link ? TextInputType.url : null,
            decoration: InputDecoration(
              border: kFieldBorder,
              labelText: widget.label,
              hintText: widget.hint,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _done(),
          ),
          if (_day case final day?) ...[
            const SizedBox(height: kSpace8),
            ListTile(
              key: const Key('library-add-day'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(AppIcons.calendarDate),
              title: Text(humanDate(day)),
              onTap: _pickDay,
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _ready ? _done : null,
        child: Text(widget.action),
      ),
    ],
  );
}
