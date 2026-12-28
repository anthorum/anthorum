import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

// Frame: iade_calendar_dialog
/// The calendars of the school: a person's classes and the lab's schedule.
class IadeCalendarDialog extends StatefulWidget {
  const IadeCalendarDialog({super.key});
  @override
  State<IadeCalendarDialog> createState() => _IadeCalendarDialogState();
}

class _IadeCalendarDialogState extends State<IadeCalendarDialog> {
  bool classes = true, lab = true, unsaid = false;
  final group = TextEditingController(),
      programme = TextEditingController(),
      degree = TextEditingController();
  @override
  void dispose() {
    group.dispose();
    programme.dispose();
    degree.dispose();
    super.dispose();
  }

  void _said(String _) {
    if (unsaid) setState(() => unsaid = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('IADE calendars'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CheckboxListTile(
            value: classes,
            onChanged: (v) => setState(() => classes = v ?? false),
            title: const Text('My classes'),
            contentPadding: EdgeInsets.zero,
          ),
          if (classes) ...[
            TextField(
              controller: group,
              onChanged: _said,
              decoration: InputDecoration(
                border: kFieldBorder,
                labelText: 'Group',
                errorText: unsaid
                    ? 'Type a group, a programme or a degree'
                    : null,
                errorMaxLines: 3,
              ),
            ),
            TextField(
              controller: programme,
              onChanged: _said,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'Programme (optional)',
              ),
            ),
            TextField(
              controller: degree,
              onChanged: _said,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'Degree (optional)',
              ),
            ),
          ],
          CheckboxListTile(
            value: lab,
            onChanged: (v) => setState(() => lab = v ?? false),
            title: const Text('Lab schedule'),
            contentPadding: EdgeInsets.zero,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          // Without any of them it would be every class of the school.
          if (classes &&
              [group, programme, degree].every((c) => c.text.trim().isEmpty)) {
            return setState(() => unsaid = true);
          }
          Navigator.pop(context, [
            if (classes)
              {
                'id': 'classes-${DateTime.now().microsecondsSinceEpoch}',
                'kind': 'iade-timetable',
                'name': 'IADE classes',
                'url':
                    'https://berlogabob.github.io/iade-lab-schedule/all.json',
                'hours': 6,
                'group': group.text.trim(),
                'programme': programme.text.trim(),
                'degree': degree.text.trim(),
              },
            if (lab)
              {
                'id': 'lab-${DateTime.now().microsecondsSinceEpoch}',
                'kind': 'ics',
                'name': 'IADE lab schedule',
                'url':
                    'https://berlogabob.github.io/openlabtwin/calendar/lab.ics',
                'hours': 6,
              },
          ]);
        },
        child: const Text('Save'),
      ),
    ],
  );
}
