import 'package:material_ui/material_ui.dart';

// Frame: update_available_dialog
/// Offers a newer Anthorum release: its notes, Later, and [action] ("Install"
/// on Android, "Update & restart" on desktop). Pops true for [action].
class UpdateAvailableDialog extends StatelessWidget {
  const UpdateAvailableDialog({
    super.key,
    required this.version,
    required this.notes,
    required this.action,
  });

  final String version;
  final String notes;
  final String action;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Update available · $version'),
    content: SingleChildScrollView(
      child: Text(notes.isEmpty ? 'A newer version is available.' : notes),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Later'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(action),
      ),
    ],
  );
}
