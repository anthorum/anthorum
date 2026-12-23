part of '../rich_editor.dart';

/// [root]'s flat children cut to text offsets [from, to); a WidgetSpan
/// (chip) counts as one character, as in `visibleText`.
TextSpan _sliceSpan(TextSpan root, int from, int to) {
  final out = <InlineSpan>[];
  var pos = 0;
  for (final child in root.children ?? const <InlineSpan>[]) {
    if (pos >= to) break;
    if (child is TextSpan) {
      final text = child.text ?? '';
      final a = math.max(from, pos);
      final b = math.min(to, pos + text.length);
      if (a < b) {
        out.add(
          a == pos && b == pos + text.length
              ? child
              : TextSpan(
                  text: text.substring(a - pos, b - pos),
                  style: child.style,
                  recognizer: child.recognizer,
                ),
        );
      }
      pos += text.length;
    } else {
      if (pos >= from) out.add(child);
      pos += 1;
    }
  }
  return TextSpan(style: root.style, children: out);
}

void _addTextSpans(
  List<InlineSpan> target,
  String text,
  int global, {
  required TextStyle style,
  required TextRange composing,
  TextRange? revealRange,
  List<TextRange> hiddenRanges = const [],
  TextStyle? hiddenStyle,
}) {
  if (hiddenRanges.isNotEmpty && text.isNotEmpty) {
    var cursor = 0;
    for (final range in hiddenRanges) {
      final start = math.max(global, range.start);
      final end = math.min(global + text.length, range.end);
      if (start >= end) continue;
      if (start > global + cursor) {
        _addTextSpans(
          target,
          text.substring(cursor, start - global),
          global + cursor,
          style: style,
          composing: composing,
          revealRange: revealRange,
        );
      }
      target.add(
        TextSpan(
          // A hidden newline is drawn as a zero-width space (same length, so
          // offsets hold): a real line break keeps the field's strut height
          // and left a blank line per hidden line in the editor.
          text: text
              .substring(start - global, end - global)
              .replaceAll('\n', '\u200B'),
          style:
              hiddenStyle ??
              style.copyWith(
                fontSize: 0.01,
                height: 0,
                color: style.color?.withValues(alpha: 0),
              ),
        ),
      );
      cursor = end - global;
    }
    if (cursor < text.length) {
      _addTextSpans(
        target,
        text.substring(cursor),
        global + cursor,
        style: style,
        composing: composing,
        revealRange: revealRange,
      );
    }
    return;
  }
  final start = math.max(global, composing.start);
  final end = math.min(global + text.length, composing.end);
  if (!composing.isValid || start >= end) {
    _addRevealTextSpan(target, text, global, style, revealRange);
    return;
  }
  if (start > global) {
    _addRevealTextSpan(
      target,
      text.substring(0, start - global),
      global,
      style,
      revealRange,
    );
  }
  target.add(
    TextSpan(
      text: text.substring(start - global, end - global),
      style: style.copyWith(decoration: TextDecoration.underline),
    ),
  );
  if (end < global + text.length) {
    _addRevealTextSpan(
      target,
      text.substring(end - global),
      end,
      style,
      revealRange,
    );
  }
}

void _addRevealTextSpan(
  List<InlineSpan> target,
  String text,
  int global,
  TextStyle style,
  TextRange? revealRange,
) {
  if (text.isEmpty ||
      revealRange == null ||
      revealRange.end <= global ||
      revealRange.start >= global + text.length) {
    target.add(TextSpan(text: text, style: style));
    return;
  }
  final start = math.max(0, revealRange.start - global);
  final end = math.min(text.length, revealRange.end - global);
  if (start > 0) {
    target.add(TextSpan(text: text.substring(0, start), style: style));
  }
  target.add(
    TextSpan(
      text: text.substring(start, end),
      style: style.copyWith(backgroundColor: kSearchRevealFill),
    ),
  );
  if (end < text.length) {
    target.add(TextSpan(text: text.substring(end), style: style));
  }
}

TextStyle _styleFor(
  BuildContext context,
  TextStyle? base,
  AnthorumBlockStyle block,
  int headingLevel,
  AnthorumInlineStyle inline,
) {
  var style = base ?? DefaultTextStyle.of(context).style;
  if (block == AnthorumBlockStyle.heading) {
    final textTheme = Theme.of(context).textTheme;
    final headingStyle = switch (headingLevel) {
      1 => textTheme.headlineSmall,
      2 => textTheme.titleLarge,
      3 => textTheme.titleMedium,
      _ => textTheme.titleSmall,
    };
    style = style.merge(headingStyle);
  }
  if (block == AnthorumBlockStyle.bulletList) {
    style = style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  }
  final decorations = <TextDecoration>[
    if (inline.strike) TextDecoration.lineThrough,
    if (inline.underline) TextDecoration.underline,
  ];
  return style.copyWith(
    fontWeight: inline.bold ? FontWeight.bold : style.fontWeight,
    fontStyle: inline.italic ? FontStyle.italic : style.fontStyle,
    decoration: decorations.isEmpty
        ? style.decoration
        : TextDecoration.combine(decorations),
    fontFamily: inline.mono ? kMonoFontFamily : style.fontFamily,
    fontFamilyFallback: inline.mono
        ? kMonoFontFallback
        : style.fontFamilyFallback,
    fontSize: inline.mono && style.fontSize != null
        ? style.fontSize! * 0.9
        : style.fontSize,
    backgroundColor: inline.highlight != null
        ? _highlightColor(inline.highlight!, Theme.of(context).brightness)
        : style.backgroundColor,
  );
}

/// Line starts every [linesPerChunk] lines in [from, to): the static text
/// around the editing window is split so each chunk is laid out once.
List<int> _chunkStarts(
  String text,
  int from,
  int to, {
  int linesPerChunk = 20,
}) {
  if (from >= to) return const [];
  final starts = [from];
  var lines = 0;
  for (var i = from; i < to - 1; i++) {
    if (text.codeUnitAt(i) == 0x0A && ++lines == linesPerChunk) {
      starts.add(i + 1);
      lines = 0;
    }
  }
  return starts;
}

/// Static text outside the editing window; a tap places the caret at the
/// tapped character.
class _StaticChunk extends StatefulWidget {
  const _StaticChunk({
    required this.span,
    required this.strutStyle,
    required this.onTapOffset,
  });

  final TextSpan span;
  final StrutStyle? strutStyle;
  final ValueChanged<int> onTapOffset;

  @override
  State<_StaticChunk> createState() => _StaticChunkState();
}

class _StaticChunkState extends State<_StaticChunk> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapUp: (details) {
      final paragraph = _key.currentContext?.findRenderObject();
      if (paragraph is! RenderParagraph) return;
      widget.onTapOffset(
        paragraph
            .getPositionForOffset(
              paragraph.globalToLocal(details.globalPosition),
            )
            .offset,
      );
    },
    child: RichText(
      key: _key,
      text: widget.span,
      strutStyle: widget.strutStyle,
    ),
  );
}

bool _taskHasStrip(AnthorumBlock block) {
  if (block.style != AnthorumBlockStyle.taskLine) return false;
  final source = block.originalSource;
  final priority = taskField(source, 'priority') ?? 'normal';
  return priority != 'normal' ||
      taskField(source, 'due') != null ||
      taskField(source, 'scheduled') != null ||
      taskField(source, 'recurrence') != null ||
      taskClocked(source, taskField(source, 'id')!).isNotEmpty;
}

/// Paint after EditableText, using its actual wrapping and scroll geometry.
class _TaskStripFlow extends FlowDelegate {
  _TaskStripFlow({
    required this.controller,
    required this.window,
    required this.failedJobs,
    required this.editable,
    required this.origin,
    required super.repaint,
  });
  final AnthorumEditingController controller;
  final AnthorumWindowController? window;
  final Map<String, ProcessingJob> failedJobs;
  final RenderEditable? Function() editable;
  final RenderBox? Function() origin;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.min(360, math.max(0, constraints.maxWidth - 36)),
      );

  @override
  void paintChildren(FlowPaintingContext context) {
    final field = editable();
    final box = origin();
    if (field == null || box == null || !field.hasSize) return;
    var child = 0;
    for (final range in controller.document._ranges) {
      final block = controller.document.blocks[range.index];
      if (block.style != AnthorumBlockStyle.taskLine) {
        if (failedJobs.containsKey(block.id)) {
          final offset = range.end - (window?.start ?? 0);
          final current = child++;
          if (offset >= 0 && offset <= field.plainText.length) {
            final reservedHeight = context.getChildSize(current)!.height + 2;
            if (controller.failedArticleStripHeights[block.id] !=
                reservedHeight) {
              controller.failedArticleStripHeights[block.id] = reservedHeight;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (box.attached) controller.refreshTaskStripLayout();
              });
            }
            final caret = field.getLocalRectForCaret(
              TextPosition(offset: offset),
            );
            final point = box.globalToLocal(
              field.localToGlobal(caret.bottomLeft),
            );
            if (point.dy > 0 && point.dy - caret.height < context.size.height) {
              context.paintChild(
                current,
                transform: Matrix4.translationValues(18, point.dy + 2, 0),
              );
            }
          }
        }
        continue;
      }
      final start = range.start - (window?.start ?? 0);
      final checkbox = child++;
      if (start >= 0 && start + 2 <= field.plainText.length) {
        final caret = field.getLocalRectForCaret(TextPosition(offset: start));
        final end = field.getLocalRectForCaret(TextPosition(offset: start + 2));
        final point = box.globalToLocal(field.localToGlobal(caret.topLeft));
        if (point.dy + caret.height > 0 && point.dy < context.size.height) {
          final size = context.getChildSize(checkbox)!;
          final reach = point.dx.clamp(0.0, kSpace24);
          context.paintChild(
            checkbox,
            // Wider than the sign, into the margin, to be hit with a finger.
            transform: Matrix4.translationValues(point.dx - reach, point.dy, 0)
              ..multiply(
                Matrix4.diagonal3Values(
                  (end.left - caret.left + reach) / size.width,
                  caret.height / size.height,
                  1,
                ),
              ),
          );
        }
      }
      if (!_taskHasStrip(block)) continue;
      final offset = range.end - (window?.start ?? 0);
      if (offset < 0 || offset > field.plainText.length) {
        child++;
        continue;
      }
      final caret = field.getLocalRectForCaret(TextPosition(offset: offset));
      final point = box.globalToLocal(field.localToGlobal(caret.bottomLeft));
      final size = context.getChildSize(child)!;
      final beside = point.dx + 8 + size.width <= context.size.width - 18;
      final reservedHeight = beside ? 0.0 : size.height + 2;
      if (controller.taskStripHeights[block.id] != reservedHeight) {
        controller.taskStripHeights[block.id] = reservedHeight;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (box.attached) controller.refreshTaskStripLayout();
        });
      }
      final current = child++;
      if (point.dy <= 0 || point.dy - caret.height >= context.size.height) {
        continue;
      }
      context.paintChild(
        current,
        transform: Matrix4.translationValues(
          beside ? point.dx + 8 : 18,
          beside ? point.dy - caret.height : point.dy + 2,
          0,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(_TaskStripFlow oldDelegate) => true;
}

/// A coloured background over visible-text offsets [start, end) of a read
/// view (a chip counts one character, as in `visibleText`): an annotation's
/// highlight.
class ReadMark {
  const ReadMark(this.start, this.end, this.color, {this.id});

  final int start, end;
  final Color color;

  /// The annotation it draws, for taps and tests.
  final String? id;
}

/// [root] with each [marks] range painted as a background. Children that are
/// not plain leaf text keep their own look and only advance the offset.
TextSpan applyReadMarks(TextSpan root, List<ReadMark> marks) {
  if (marks.isEmpty) return root;
  final sorted = [...marks]..sort((a, b) => a.start.compareTo(b.start));
  Color? colorAt(int offset) {
    Color? found;
    for (final mark in sorted) {
      if (mark.start > offset) break;
      if (offset < mark.end) found = mark.color;
    }
    return found;
  }

  final out = <InlineSpan>[];
  var pos = 0;
  for (final child in root.children ?? const <InlineSpan>[]) {
    if (child is! TextSpan || child.children != null) {
      out.add(child);
      pos += child is TextSpan
          ? child.toPlainText(includeSemanticsLabels: false).length
          : 1;
      continue;
    }
    final text = child.text ?? '';
    var runStart = 0;
    for (var i = 1; i <= text.length; i++) {
      final boundary =
          i == text.length || colorAt(pos + i) != colorAt(pos + i - 1);
      if (!boundary) continue;
      final color = colorAt(pos + runStart);
      out.add(
        color == null && runStart == 0 && i == text.length
            ? child
            : TextSpan(
                text: text.substring(runStart, i),
                style: color == null
                    ? child.style
                    : (child.style ?? const TextStyle()).copyWith(
                        backgroundColor: color,
                      ),
                recognizer: child.recognizer,
              ),
      );
      runStart = i;
    }
    pos += text.length;
  }
  return TextSpan(style: root.style, children: out);
}

/// A selection in a read view: [start]..[end] in its visible text.
class ReadSelection {
  const ReadSelection({
    required this.visibleText,
    required this.start,
    required this.end,
  });

  final String visibleText;
  final int start, end;
  String get quote => visibleText.substring(start, end);
}

/// One extra entry of a read view's selection menu.
class ReadSelectionAction {
  const ReadSelectionAction(this.label, this.onSelected);

  final String label;
  final void Function(ReadSelection selection) onSelected;
}

/// Where [selected] sits in [visible]: the occurrence nearest [approxStart]
/// (the selection's offset counting chip text, so never before the real
/// one), or null when the text crosses a chip and cannot be found.
ReadSelection? locateReadSelection(
  String visible,
  String selected,
  int? approxStart,
) {
  final quote = selected.trim();
  if (quote.isEmpty) return null;
  int? best;
  var from = 0;
  while (true) {
    final found = visible.indexOf(quote, from);
    if (found < 0) break;
    if (best == null ||
        (approxStart != null &&
            (found - approxStart).abs() < (best - approxStart).abs())) {
      best = found;
    }
    from = found + 1;
  }
  if (best == null) return null;
  return ReadSelection(
    visibleText: visible,
    start: best,
    end: best + quote.length,
  );
}

/// Highlights for [annotations] that still anchor in [visible]: own
/// highlights yellow, comments blue, tags green, entity links pink;
/// resolved ones are not drawn.
List<ReadMark> annotationMarks(
  String visible,
  List<Annotation> annotations,
  Brightness brightness,
) => [
  for (final a in annotations)
    if (!a.resolved)
      if (anchorAnnotation(visible, a) case final at?)
        ReadMark(
          at.start,
          at.end,
          _highlightColor(switch (a.kind) {
            AnnotationKind.highlight => switch (a.color) {
              'green' => kHighlightGreen,
              'blue' => kHighlightBlue,
              'pink' => kHighlightPink,
              _ => kHighlightYellow,
            },
            AnnotationKind.comment => kHighlightBlue,
            AnnotationKind.tag => kHighlightGreen,
            AnnotationKind.entity => kHighlightPink,
          }, brightness),
          id: a.id,
        ),
];
