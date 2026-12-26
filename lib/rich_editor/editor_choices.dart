import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart' show MagicAction, kHighlightNone;

/// Icon and label shown for each [MagicAction] \u2014 the single source of truth
/// reused by both the Magic bottom-sheet menu (`app_mobile.dart`) and the
/// inline "/" command palette.
const Map<MagicAction, (IconData, String)> kMagicActionDisplay = {
  MagicAction.noteLink: (AppIcons.link, 'Page link'),
  MagicAction.mention: (Icons.alternate_email, 'Mention'),
  MagicAction.tag: (Icons.tag, 'Tag'),
  MagicAction.task: (Icons.task_alt, 'Task'),
  MagicAction.date: (AppIcons.calendarDate, 'Date'),
  MagicAction.time: (AppIcons.schedule, 'Time'),
  MagicAction.project: (Icons.work_outline, 'Part of…'),
  MagicAction.citation: (Icons.format_quote, 'Citation'),
  MagicAction.attachment: (Icons.attach_file, 'Attachment'),
  MagicAction.audio: (Icons.graphic_eq, 'Audio'),
  MagicAction.heading: (Icons.title, 'Heading'),
  MagicAction.bold: (Icons.format_bold, 'Bold'),
  MagicAction.italic: (Icons.format_italic, 'Italic'),
  MagicAction.strike: (Icons.format_strikethrough, 'Strikethrough'),
  MagicAction.underline: (Icons.format_underline, 'Underline'),
  MagicAction.mono: (Icons.code, 'Monospace'),
  MagicAction.highlight: (Icons.border_color, 'Highlight'),
  MagicAction.table: (Icons.table_chart, 'Table'),
  MagicAction.equation: (Icons.functions, 'Equation'),
  MagicAction.block: (Icons.dashboard_customize_outlined, 'Blocks'),
  MagicAction.report: (Icons.picture_as_pdf, 'Report'),
  MagicAction.articles: (Icons.article_outlined, 'Save links as articles'),
  MagicAction.draft: (Icons.edit_note, 'Draft note'),
};

const Map<String, List<MagicAction>> kMagicActionGroups = {
  'Insert': [
    MagicAction.noteLink,
    MagicAction.mention,
    MagicAction.tag,
    MagicAction.date,
    MagicAction.time,
    MagicAction.citation,
    MagicAction.attachment,
    MagicAction.audio,
    MagicAction.equation,
    MagicAction.block,
    MagicAction.draft,
  ],
  'Text style': [
    MagicAction.bold,
    MagicAction.italic,
    MagicAction.underline,
    MagicAction.strike,
    MagicAction.highlight,
    MagicAction.mono,
  ],
  'Structure': [
    MagicAction.task,
    MagicAction.project,
    MagicAction.heading,
    MagicAction.table,
    MagicAction.report,
    MagicAction.articles,
  ],
};

/// Verbatim Typst fill expressions for the four toolbar palette swatches.
/// `#highlight[...]` with no `fill:` argument (stored as `''`) renders with
/// Typst's own default fill, which is close to but not identical to
/// [kHighlightYellow] below.
const kHighlightYellow = 'rgb("#FFF59D")';
const kHighlightGreen = 'rgb("#C8E6C9")';
const kHighlightPink = 'rgb("#F8BBD0")';
const kHighlightBlue = 'rgb("#B3E5FC")';

const Map<String, Color> _highlightPalette = {
  '': Color(0xFFFFF59D),
  kHighlightYellow: Color(0xFFFFF59D),
  kHighlightGreen: Color(0xFFC8E6C9),
  kHighlightPink: Color(0xFFF8BBD0),
  kHighlightBlue: Color(0xFFB3E5FC),
};

/// Unknown/custom fill expressions (round-tripped verbatim but not in the
/// palette) fall back to this neutral tint rather than no highlight at all.
/// Shared by [highlightColor] (painting) and [highlightSwatchColor] (menu
/// UI) so the two never disagree about what an unrecognized fill looks like.
Color _paletteColor(String fill) =>
    _highlightPalette[fill] ?? const Color(0x339E9E9E);

Color highlightColor(String fill, Brightness brightness) {
  final color = _paletteColor(fill);
  return brightness == Brightness.dark
      ? Color.lerp(Colors.black.withValues(alpha: color.a), color, 0.4)!
      : color;
}

/// The highlight palette as offered to the user, in menu order: the verbatim
/// Typst `fill:` expression paired with its label. Single source of truth for
/// the toolbar's long-press menu and the Magic/slash colour picker, so the two
/// can never drift apart.
const List<(String, String)> kHighlightChoices = [
  ('', 'Default'),
  (kHighlightYellow, 'Yellow'),
  (kHighlightGreen, 'Green'),
  (kHighlightPink, 'Pink'),
  (kHighlightBlue, 'Blue'),
  (kHighlightNone, 'Remove highlight'),
];

/// The swatch colour for a [kHighlightChoices] fill, for menu UI. Public
/// counterpart to the private `highlightColor` used during painting.
/// [kHighlightNone] ("remove") gets no fill at all rather than a tint.
Color highlightSwatchColor(String fill) =>
    fill == kHighlightNone ? Colors.transparent : _paletteColor(fill);
