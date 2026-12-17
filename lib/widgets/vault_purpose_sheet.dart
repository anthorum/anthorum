import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'ds/app_sheet.dart';

/// What a new vault is for (CX.6): one tap picks which extensions start on
/// (`vaultPurposes` in anthorum_core). Closing the sheet keeps Journal only;
/// Settings > Extensions changes it later.
class VaultPurposeSheet extends StatelessWidget {
  const VaultPurposeSheet({super.key});

  static const purposes = <(String, IconData, String, String)>[
    ('journal', AppIcons.daily, 'Journal only', 'Daily pages, notes, tasks'),
    ('family', AppIcons.family, 'Family', 'Adds the family tree'),
    ('research', AppIcons.research, 'Research', 'Adds papers and citations'),
    ('lab', Icons.science_outlined, 'Lab', 'Adds lab loans and scanning'),
    (
      'digitisation',
      AppIcons.scan,
      'Digitisation',
      'Adds scanning paper into collections',
    ),
    ('everything', Icons.apps, 'Everything', 'All seven extensions'),
  ];

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'What is this vault for?',
    children: [
      for (final (id, icon, title, subtitle) in purposes)
        ListTile(
          key: ValueKey('vault-purpose-$id'),
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          onTap: () => Navigator.pop(context, id),
        ),
    ],
  );
}

/// Asks what a new vault is for; null when the sheet is closed.
Future<String?> askVaultPurpose(BuildContext context) =>
    showAppSheet<String>(context, builder: (_) => const VaultPurposeSheet());
