// Surface: editor
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/scanner.dart' show PagePart;

import '../rich_editor.dart' show passageChipLabel;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

/// Lets a note link point at the whole page, one section or one passage.
///
/// Pops `(part,)`, with `(null,)` for the whole page; null when dismissed.
class LinkPartSheet extends StatelessWidget {
  const LinkPartSheet({super.key, required this.title, required this.parts});

  final String title;
  final List<PagePart> parts;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Link to $title',
    children: [
      ListTile(
        leading: const Icon(Icons.description_outlined),
        title: const Text('Whole page'),
        onTap: () => Navigator.pop<(PagePart?,)>(context, (null,)),
      ),
      for (final part in parts)
        ListTile(
          contentPadding: EdgeInsetsDirectional.only(
            start: kSpace16 * (part.passage == null ? part.level : 1),
            end: kSpace16,
          ),
          leading: Icon(
            part.passage == null ? Icons.short_text : Icons.format_quote,
          ),
          title: Text(
            part.passage == null
                ? part.heading!
                : passageChipLabel(part.passage!.page, part.passage!.quote),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => Navigator.pop<(PagePart?,)>(context, (part,)),
        ),
    ],
  );
}
