import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show DocumentTemplate;

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';

// Frame: new_document_sheet
/// More -> New document (DV.2): one row per template in the vault's
/// `templates/` folder, including the ones extensions ship. Picking one
/// returns it; the caller asks for the name and copies it.
class NewDocumentSheet extends StatelessWidget {
  const NewDocumentSheet({super.key, required this.templates});

  final List<DocumentTemplate> templates;

  static String subtitle(DocumentTemplate t) => [
    if (t.description.isNotEmpty) t.description,
    if (t.style != null) 'Citations: ${t.style}',
  ].join(' · ');

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'New document',
    subtitle: 'Something you will hand in, built from a template',
    children: [
      for (final t in templates)
        AppTile(
          icon: Icons.description_outlined,
          title: t.name,
          subtitle: subtitle(t).isEmpty ? t.folder : subtitle(t),
          onTap: () => Navigator.pop(context, t),
        ),
      if (templates.isEmpty)
        const AppTile(
          icon: Icons.info_outline,
          title: 'No templates yet',
          subtitle: 'Add a folder with a template.json under templates/',
          enabled: false,
        ),
    ],
  );
}
