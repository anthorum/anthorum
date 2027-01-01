import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show DocumentTemplate;

import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/guarded.dart';

// Frame: new_document_sheet, new_document_empty
/// More -> New document (DV.2): one row per template in the vault's
/// `templates/` folder, including the ones extensions ship. Picking one
/// returns it; the caller asks for the name and copies it. With none there,
/// a button adds a first one.
class NewDocumentSheet extends StatefulWidget {
  const NewDocumentSheet({
    super.key,
    required this.templates,
    required this.addTemplate,
  });

  final List<DocumentTemplate> templates;

  /// Writes a first template into the vault.
  final Future<DocumentTemplate> Function() addTemplate;

  static String subtitle(DocumentTemplate t) => [
    if (t.description.isNotEmpty) t.description,
    if (t.style != null) 'Citations: ${t.style}',
  ].join(' · ');

  @override
  State<NewDocumentSheet> createState() => _NewDocumentSheetState();
}

class _NewDocumentSheetState extends State<NewDocumentSheet> {
  late var templates = widget.templates;
  bool _adding = false;

  Future<void> _add() async {
    setState(() => _adding = true);
    await guarded(context, 'add a template', () async {
      final added = await widget.addTemplate();
      templates = [added];
      return true;
    });
    if (mounted) setState(() => _adding = false);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'New document',
    subtitle: 'Something you will hand in, built from a template',
    children: [
      for (final t in templates)
        AppTile(
          icon: Icons.description_outlined,
          title: t.name,
          subtitle: NewDocumentSheet.subtitle(t).isEmpty
              ? t.folder
              : NewDocumentSheet.subtitle(t),
          onTap: () => Navigator.pop(context, t),
        ),
      if (templates.isEmpty)
        AppEmptyState(
          icon: Icons.description_outlined,
          title: 'No templates yet',
          hint: 'A template gives a document its look and its parts.',
          primaryAction: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, kMinTapTarget),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: _adding ? null : _add,
            child: const Text('Add a template'),
          ),
        ),
    ],
  );
}
