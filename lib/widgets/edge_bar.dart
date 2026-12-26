import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'edge_marks.dart';

/// The ends most arrows need; the rest sit behind "More shapes…".
const _commonEnds = {'none': 'None', 'arrow': 'Arrow', 'open': 'Open'};
const _moreEnds = {
  'crow-one': 'One',
  'crow-many': 'Many',
  'zero-one': 'Zero or one',
  'zero-many': 'Zero or many',
  'inherit': 'Inherits',
  'compose': 'Is part of',
  'aggregate': 'Is made of',
};
const _lines = {'solid': 'Solid', 'dashed': 'Dashed', 'dotted': 'Dotted'};

/// The floating bar of the selected arrow: Start, End, Line, Label and the
/// bin. Every choice goes to [onChanged] at once.
class EdgeBar extends StatefulWidget {
  const EdgeBar({
    super.key,
    required this.edge,
    required this.semanticLabel,
    required this.onChanged,
    required this.onDelete,
    required this.onLabelClosed,
  });
  final BoardEdge edge;
  final String semanticLabel;
  final ValueChanged<BoardEdge> onChanged;
  final VoidCallback onDelete;

  /// The label field closed: the board takes the keyboard again.
  final VoidCallback onLabelClosed;

  @override
  State<EdgeBar> createState() => _EdgeBarState();
}

class _EdgeBarState extends State<EdgeBar> {
  bool labelling = false;

  BoardEdge get edge => widget.edge;

  /// A menu at the button [at]; gives the picked value.
  Future<String?> menu(
    BuildContext at,
    List<PopupMenuEntry<String>> items,
  ) async {
    final button = at.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(at).overlay!.context.findRenderObject()! as RenderBox;
    return showMenu<String>(
      context: at,
      position: RelativeRect.fromRect(
        button.localToGlobal(Offset.zero, ancestor: overlay) & button.size,
        Offset.zero & overlay.size,
      ),
      items: items,
    );
  }

  /// [group] is `head` (the End button) or `tail` (the Start button).
  Future<void> pickEnd(BuildContext at, String group) async {
    final style = edgeStyleOf(edge);
    final current = group == 'head' ? style.head : style.tail;
    PopupMenuItem<String> item(String value, String name) => PopupMenuItem(
      key: ValueKey('edge-$group-$value'),
      value: value,
      child: _EndRow(
        picture: EdgeEndPicture(value, atStart: group == 'tail'),
        name: name,
        selected: value == current,
      ),
    );
    var picked = await menu(at, [
      for (final e in _commonEnds.entries) item(e.key, e.value),
      const PopupMenuItem(
        value: 'more',
        child: _EndRow(
          picture: SizedBox(width: kIconLarge),
          name: 'More shapes…',
          selected: false,
        ),
      ),
    ]);
    if (picked == 'more') {
      if (!at.mounted) return;
      picked = await menu(at, [
        for (final e in _moreEnds.entries) item(e.key, e.value),
      ]);
    }
    if (picked == null || !mounted) return;
    widget.onChanged(
      group == 'head'
          ? edgeWithStyle(edge, head: picked)
          : edgeWithStyle(edge, tail: picked),
    );
  }

  Future<void> pickLine(BuildContext at) async {
    final current = edgeStyleOf(edge).style;
    final picked = await menu(at, [
      for (final e in _lines.entries)
        PopupMenuItem(
          key: ValueKey('edge-line-${e.key}'),
          value: e.key,
          child: Semantics(
            label: e.value,
            selected: e.key == current,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                EdgeLinePicture(e.key),
                const SizedBox(width: kSpace12),
                Opacity(
                  opacity: e.key == current ? 1 : 0,
                  child: const Icon(Icons.check, size: kIconSmall),
                ),
              ],
            ),
          ),
        ),
    ]);
    if (picked == null || !mounted) return;
    widget.onChanged(edgeWithStyle(edge, style: picked));
  }

  void closeLabel() {
    setState(() => labelling = false);
    widget.onLabelClosed();
  }

  Widget button(String name, String id, void Function(BuildContext) onTap) =>
      Builder(
        builder: (at) => TextButton(
          key: ValueKey('edge-bar-$id'),
          style: TextButton.styleFrom(
            minimumSize: const Size(kMinTapTarget, kMinTapTarget),
            padding: const EdgeInsets.symmetric(horizontal: kSpace12),
          ),
          onPressed: () => onTap(at),
          child: Text(name),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: widget.semanticLabel,
      child: Material(
        key: const ValueKey('edge-bar'),
        elevation: kElevation2,
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(kRadiusMedium),
        child: Padding(
          padding: const EdgeInsets.all(kSpace4),
          child: labelling
              ? SizedBox(
                  width: 320,
                  child: Row(
                    children: [
                      Expanded(
                        child: CallbackShortcuts(
                          bindings: {
                            const SingleActivator(LogicalKeyboardKey.escape):
                                closeLabel,
                          },
                          child: Semantics(
                            label: edge.label.isEmpty ? null : 'Label',
                            child: TextFormField(
                              key: const ValueKey('edge-label'),
                              initialValue: edge.label,
                              autofocus: true,
                              decoration: const InputDecoration(
                                border: kFieldBorder,
                                isDense: true,
                                hintText: 'Label',
                              ),
                              onChanged: (v) => widget.onChanged(
                                BoardEdge(
                                  id: edge.id,
                                  from: edge.from,
                                  to: edge.to,
                                  label: v,
                                  extra: edge.extra,
                                ),
                              ),
                              onFieldSubmitted: (_) => closeLabel(),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close label',
                        onPressed: closeLabel,
                        icon: const Icon(Icons.check),
                      ),
                    ],
                  ),
                )
              // Large text takes a second line instead of leaving the phone.
              : Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    button('Start', 'start', (at) => pickEnd(at, 'tail')),
                    button('End', 'end', (at) => pickEnd(at, 'head')),
                    button('Line', 'line', pickLine),
                    button(
                      'Label',
                      'label',
                      (_) => setState(() => labelling = true),
                    ),
                    IconButton(
                      tooltip: 'Delete line',
                      color: colors.error,
                      onPressed: widget.onDelete,
                      icon: const Icon(AppIcons.delete),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _EndRow extends StatelessWidget {
  const _EndRow({
    required this.picture,
    required this.name,
    required this.selected,
  });
  final Widget picture;
  final String name;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        picture,
        const SizedBox(width: kSpace12),
        Flexible(child: Text(name)),
        const SizedBox(width: kSpace12),
        Opacity(
          opacity: selected ? 1 : 0,
          child: const Icon(Icons.check, size: kIconSmall),
        ),
      ],
    ),
  );
}

/// One arrow end on a short line, drawn as on the canvas.
class EdgeEndPicture extends StatelessWidget {
  const EdgeEndPicture(this.kind, {super.key, required this.atStart});
  final String kind;

  /// The mark sits at the left end, as the Start of a line read left to right.
  final bool atStart;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(kIconLarge, kIcon),
    painter: _PicturePainter(
      end: kind,
      atStart: atStart,
      colors: Theme.of(context).colorScheme,
    ),
  );
}

/// A line style, drawn as on the canvas.
class EdgeLinePicture extends StatelessWidget {
  const EdgeLinePicture(this.style, {super.key});
  final String style;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(kIconLarge * 2, kIcon),
    painter: _PicturePainter(
      line: style,
      colors: Theme.of(context).colorScheme,
    ),
  );
}

class _PicturePainter extends CustomPainter {
  const _PicturePainter({
    this.line = 'solid',
    this.end = 'none',
    this.atStart = false,
    required this.colors,
  });
  final String line, end;
  final bool atStart;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final left = Offset(math.min(1, size.width), y);
    final right = Offset(size.width - 1, y);
    final (tip, from) = atStart ? (left, right) : (right, left);
    final paint = Paint()
      ..color = colors.onSurface
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    paintEdgeLine(canvas, [from, tip], line, paint);
    paintEdgeEnd(
      canvas,
      end,
      tip,
      from,
      color: colors.onSurface,
      surface: colors.surfaceContainer,
    );
  }

  @override
  bool shouldRepaint(_PicturePainter old) =>
      old.line != line ||
      old.end != end ||
      old.atStart != atStart ||
      old.colors != colors;
}

/// Puts the arrow bar at the line without covering [avoid], the arrow's
/// middle: under it, or over it when there is no room under. On a phone it
/// sits above the bottom edge. It never leaves the window.
class EdgeBarLayout extends SingleChildLayoutDelegate {
  const EdgeBarLayout({
    required this.avoid,
    required this.phone,
    this.bottomInset = 0,
  });
  final Rect avoid;
  final bool phone;
  final double bottomInset;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - 2 * kSpace8),
        maxHeight: constraints.maxHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double inside(double v, double room, double child) =>
        v.clamp(kSpace8, math.max(kSpace8, room - child - kSpace8));
    final x = inside(
      (phone ? size.width / 2 : avoid.center.dx) - childSize.width / 2,
      size.width,
      childSize.width,
    );
    final room = size.height - bottomInset;
    final lowest = room - childSize.height - kSpace8;
    double y;
    if (phone) {
      y = lowest;
      if (avoid.overlaps(Offset(x, y) & childSize)) {
        y = avoid.top - childSize.height;
      }
    } else {
      y = avoid.bottom <= lowest ? avoid.bottom : avoid.top - childSize.height;
    }
    return Offset(x, inside(y, room, childSize.height));
  }

  @override
  bool shouldRelayout(EdgeBarLayout old) =>
      old.avoid != avoid ||
      old.phone != phone ||
      old.bottomInset != bottomInset;
}
