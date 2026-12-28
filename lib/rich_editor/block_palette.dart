import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart';
import 'divider_spec.dart';
import 'package:anthorum_ui/ds/ds.dart';

enum BlockSection { structure, callouts, references }

class BlockTile {
  const BlockTile({
    required this.id,
    required this.section,
    required this.icon,
    required this.label,
    required this.preview,
    this.action,
    this.inline = false,
  });

  final String id;
  final BlockSection section;
  final IconData icon;
  final String label;
  final String preview;
  final MagicAction? action;
  final bool inline;
}

// Surface: editor
const List<BlockTile> kBlockTiles = [
  BlockTile(
    id: 'divider',
    section: BlockSection.structure,
    icon: Icons.horizontal_rule,
    label: 'Divider',
    preview: 'a thin rule',
  ),
  BlockTile(
    id: 'page-break',
    section: BlockSection.structure,
    icon: Icons.insert_page_break,
    label: 'Page break',
    preview: 'new page',
  ),
  BlockTile(
    id: 'columns',
    section: BlockSection.structure,
    icon: Icons.view_column,
    label: 'Columns',
    preview: 'side by side',
  ),
  BlockTile(
    id: 'outline',
    section: BlockSection.structure,
    icon: Icons.list,
    label: 'Outline',
    preview: 'heading list',
  ),
  BlockTile(
    id: 'note',
    section: BlockSection.callouts,
    icon: Icons.sticky_note_2,
    label: 'Note',
    preview: 'neutral aside',
  ),
  BlockTile(
    id: 'tip',
    section: BlockSection.callouts,
    icon: Icons.lightbulb,
    label: 'Tip',
    preview: 'helpful hint',
  ),
  BlockTile(
    id: 'warning',
    section: BlockSection.callouts,
    icon: AppIcons.warning,
    label: 'Warning',
    preview: 'something to avoid',
  ),
  BlockTile(
    id: 'quote',
    section: BlockSection.callouts,
    icon: Icons.format_quote,
    label: 'Quote',
    preview: 'quoted words',
  ),
  BlockTile(
    id: 'footnote',
    section: BlockSection.references,
    icon: Icons.vertical_align_bottom,
    label: 'Footnote',
    preview: 'page-foot note',
    inline: true,
  ),
  BlockTile(
    id: 'citation',
    section: BlockSection.references,
    icon: Icons.menu_book,
    label: 'Citation',
    preview: 'cited source',
    action: MagicAction.citation,
  ),
  BlockTile(
    id: 'figure',
    section: BlockSection.references,
    icon: Icons.image,
    label: 'Figure',
    preview: 'picture, caption',
  ),
  BlockTile(
    id: 'math',
    section: BlockSection.references,
    icon: Icons.functions,
    label: 'Math',
    preview: 'an equation',
    action: MagicAction.equation,
  ),
];

final Map<String, String> kBlockSnippets = {
  'columns': r'''#columns(2)[Left #colbreak() Right]''',
  'page-break': r'''#pagebreak()''',
  'outline': r'''#outline()''',
  'figure':
      r'''#figure(rect(width: 60%, height: 3cm, fill: luma(92%)), caption: [Caption])''',
  'footnote': r'''#footnote[Footnote text]''',
  'quote': r'''#quote(block: true, attribution: [Source])[Quote text]''',
  'note':
      r'''#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + blue))[*Note* Text]''',
  'tip':
      r'''#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + green))[*Tip* Text]''',
  'warning':
      r'''#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + orange))[*Warning* Text]''',
  'divider': dividerSource((thickness: 1.0, dash: 'solid')),
};

bool blockTileReady(BlockTile t) =>
    kBlockSnippets.containsKey(t.id) || t.action != null;

// Frame: w67_block_palette
class BlockPaletteSheet extends StatelessWidget {
  const BlockPaletteSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget tile(BlockTile t) => Expanded(
      child: InkWell(
        key: Key('block-tile-${t.id}'),
        borderRadius: kRadiusListTile,
        onTap: () => Navigator.pop(context, t.id),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinTapTarget + kSpace16,
          ),
          child: Padding(
            padding: const EdgeInsets.all(kSpace8),
            child: Row(
              children: [
                Icon(t.icon),
                const SizedBox(width: kSpace8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(t.label, style: theme.textTheme.labelLarge),
                      Text(t.preview, style: theme.textTheme.labelMedium),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return AppSheet(
      title: 'Blocks',
      children: [
        for (final section in BlockSection.values) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: kSpace8),
            child: Text(switch (section) {
              BlockSection.structure => 'Structure',
              BlockSection.callouts => 'Callouts',
              BlockSection.references => 'References',
            }, style: theme.textTheme.titleMedium),
          ),
          for (final tiles in [kBlockTiles.where((t) => t.section == section)])
            for (var i = 0; i < tiles.length; i += 2)
              Row(children: [for (final t in tiles.skip(i).take(2)) tile(t)]),
        ],
      ],
    );
  }
}
