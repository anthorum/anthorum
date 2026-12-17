import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'ds/app_sheet.dart';

/// First start on a computer: where the one Anthorum folder goes
/// (docs/app-folders.md). Settings, backups and the first vault live in it,
/// so copying it is a full backup. Closing the sheet keeps the default.
class AnthorumHomeSheet extends StatelessWidget {
  const AnthorumHomeSheet({super.key});

  static const choices = <(String, IconData, String, String)>[
    (
      'default',
      AppIcons.folder,
      'Documents › Anthorum',
      'Settings, backups and your first vault in one folder',
    ),
    (
      'choose',
      Icons.drive_folder_upload_outlined,
      'Choose another folder',
      'Anthorum makes its folder there',
    ),
    (
      'existing',
      AppIcons.folderOpen,
      'Open an existing vault',
      'Settings still go in Documents › Anthorum',
    ),
  ];

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Where should Anthorum keep everything?',
    children: [
      for (final (id, icon, title, subtitle) in choices)
        ListTile(
          key: ValueKey('anthorum-home-$id'),
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          onTap: () => Navigator.pop(context, id),
        ),
    ],
  );
}

/// Asks where the Anthorum folder goes; null when the sheet is closed.
Future<String?> askAnthorumHome(BuildContext context) =>
    showAppSheet<String>(context, builder: (_) => const AnthorumHomeSheet());
