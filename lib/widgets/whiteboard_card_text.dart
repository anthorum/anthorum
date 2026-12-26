/// The words on a card of a whiteboard: the board on screen and its pictures
/// both take them from here.
library;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'whiteboard_names.dart';

/// What stands behind a [BoardLine].
enum BoardBadge { plain, low }

/// A text of a card, broken into at most [maxLines] lines.
class BoardLine {
  const BoardLine(this.text, {this.maxLines, this.icon, this.badge});
  final String text;
  final int? maxLines;
  final IconData? icon;
  final BoardBadge? badge;
}

/// The words of [card]; the ones of a person start with the name. Empty for a
/// picture and a record, which are drawn in their own way. [preview] is the
/// text of its page ([boardNotePreview]).
List<BoardLine> boardCardLines(
  BoardCard card,
  VaultIndex? index, {
  String? preview,
}) {
  final ref = card.ref, text = card.text;
  final names = BoardNames.of(index);
  switch (card.type) {
    case 'asset' || 'record' when ref != null || card.type == 'record':
      return const [];
    case 'text':
      return [BoardLine(text ?? '', maxLines: 6)];
    case 'url' when ref != null:
      final host = Uri.tryParse(ref)?.host ?? '';
      if (host.isEmpty) break;
      return [BoardLine(host, maxLines: 1), BoardLine(ref, maxLines: 3)];
    case 'note' when ref == null && text != null:
      return [BoardLine(text, maxLines: 6)];
    case 'person':
      final note = names?.note(ref);
      if (note == null) break;
      return [
        BoardLine(note.title, maxLines: 2),
        for (final line in boardPersonLines(card, preview))
          BoardLine(line, maxLines: 1),
      ];
    case 'note' || 'entity':
      final note = names?.note(ref);
      if (note == null) break;
      return [
        BoardLine(note.title, maxLines: 1, icon: iconForKind(note.kind)),
        if (!note.path.startsWith('olt:'))
          BoardLine(preview ?? '', maxLines: 3)
        else ...[
          const BoardLine('OpenLabTwin'),
          if (note.path.startsWith('olt:asset:'))
            for (final row in note.properties['stock'] as List? ?? const [])
              if (row case {'qty': final Object qty})
                BoardLine(
                  'Stock: $qty${row['unit'] == null ? '' : ' ${row['unit']}'}',
                  badge: qty is num && qty <= 0
                      ? BoardBadge.low
                      : BoardBadge.plain,
                ),
        ],
      ];
    case 'task':
      final task = names?.task(ref);
      if (task == null) break;
      return [BoardLine(task.text, maxLines: 3), BoardLine(task.status)];
  }
  return const [BoardLine('missing')];
}

/// Under a person's name: the birth line and dates of a family tree, else the
/// first line of their page.
List<String> boardPersonLines(BoardCard card, String? preview) {
  final lines = card.extra['lines'];
  if (lines is List && lines.isNotEmpty) return [for (final l in lines) '$l'];
  return [
    ...(preview ?? '').split('\n').where((l) => l.trim().isNotEmpty).take(1),
  ];
}

(Color, Color) boardBadgeColors(BoardBadge badge, ColorScheme colors) =>
    switch (badge) {
      BoardBadge.low => (colors.errorContainer, colors.onErrorContainer),
      BoardBadge.plain => (colors.surfaceContainerHighest, colors.onSurface),
    };

const boardBadgePadding = EdgeInsets.symmetric(horizontal: 6, vertical: 2);
const boardIconGap = 6.0;

/// [lines] under each other, as a card on the board shows them.
class BoardLinesView extends StatelessWidget {
  const BoardLinesView(this.lines, {super.key, this.color});

  final List<BoardLine> lines;
  final Color? color;

  Widget _line(BuildContext context, BoardLine line) {
    final text = Text(
      line.text,
      maxLines: line.maxLines,
      overflow: line.maxLines == null ? null : TextOverflow.ellipsis,
      style: color == null ? null : TextStyle(color: color),
    );
    if (line.icon case final icon?) {
      return Row(
        children: [
          Icon(icon, size: kIconDense),
          const SizedBox(width: boardIconGap),
          Expanded(child: text),
        ],
      );
    }
    if (line.badge case final badge?) {
      final (ground, words) = boardBadgeColors(
        badge,
        Theme.of(context).colorScheme,
      );
      return Container(
        padding: boardBadgePadding,
        decoration: BoxDecoration(
          color: ground,
          borderRadius: BorderRadius.circular(kRadiusSmall),
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: words),
          child: text,
        ),
      );
    }
    return text;
  }

  @override
  Widget build(BuildContext context) => lines.length == 1
      ? _line(context, lines.single)
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, line) in lines.indexed)
              // On a low card the last text gives way instead of overflowing.
              i == lines.length - 1 && line.badge == null
                  ? Flexible(child: _line(context, line))
                  : _line(context, line),
          ],
        );
}
