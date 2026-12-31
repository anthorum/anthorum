// Feature: healing
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

/// How a line of a page looks.
enum LookKind { text, bullet, number, heading, task, done, table }

/// Words of a line: [bold], or a [link] to tap.
typedef LookSpan = ({String text, bool bold, bool link});

/// One line of a page as a person sees it; a table has [cells].
class LookLine {
  const LookLine(
    this.kind, {
    this.depth = 0,
    this.number = 0,
    this.spans = const [],
    this.cells = const [],
  });
  final LookKind kind;
  final int depth, number;
  final List<LookSpan> spans;
  final List<List<List<LookSpan>>> cells;

  String get words => kind == LookKind.table
      ? cells
            .map(
              (row) => row.map((c) => c.map((s) => s.text).join()).join(', '),
            )
            .join('; ')
      : spans.map((s) => s.text).join();
}

final _token = RegExp(
  // #name(...)[label]
  r'#[\w-]+(?:\.[\w-]+)*\(((?:"(?:\\.|[^"\\])*"|[^")])*)\)'
  r'(?:\[((?:\\.|[^\]\\])*)\])?'
  // *bold*, but not the ** of Markdown
  r'|(?<![*\\\w])\*(?![*\s])((?:\\.|[^*\\])+)\*(?![*\w])'
  // \- and a line break
  r'|\\(\S)|\\(?=\s|$)',
);
final _setUp = RegExp(r'^\s*(?:#(?:import|show|let|set)\b.*|[)\]}]+)$');

List<LookSpan> _spans(String line) {
  final spans = <LookSpan>[];
  void add(String text, {bool bold = false, bool link = false}) {
    if (text.isEmpty) return;
    if (spans.isNotEmpty &&
        spans.last.bold == bold &&
        !link &&
        !spans.last.link) {
      spans.last = (text: spans.last.text + text, bold: bold, link: false);
    } else {
      spans.add((text: text, bold: bold, link: link));
    }
  }

  String plain(String text) =>
      text.replaceAllMapped(RegExp(r'\\(\S)'), (m) => m[1]!);
  var at = 0;
  for (final m in _token.allMatches(line)) {
    add(line.substring(at, m.start));
    at = m.end;
    if (m[1] != null) {
      final first = RegExp(r'^\s*"((?:\\.|[^"\\])*)"').firstMatch(m[1]!)?[1];
      add(
        plain(m[2] ?? (m[0]!.contains('date-ref') ? first ?? '' : '')),
        link: RegExp(
          r'^#(?:\w+\.)?(?:link|[\w-]+-ref|ref-note)\(',
        ).hasMatch(m[0]!),
      );
    } else if (m[3] != null) {
      add(plain(m[3]!), bold: true);
    } else {
      add(m[4] ?? '');
    }
  }
  add(line.substring(at));
  return spans;
}

/// The cells of a `#table(...)`: its top-level `[...]`.
List<List<List<LookSpan>>> _cells(String table) {
  final columns =
      int.tryParse(RegExp(r'columns:\s*(\d+)').firstMatch(table)?[1] ?? '') ??
      1;
  final columnCount = columns < 1 ? 1 : columns;
  final cells = <List<LookSpan>>[];
  var depth = 0, start = 0;
  for (var i = 0; i < table.length; i++) {
    if (table[i] == r'\') {
      i++;
    } else if (table[i] == '[' && depth++ == 0) {
      start = i + 1;
    } else if (table[i] == ']' && depth > 0 && --depth == 0) {
      cells.add(_spans(table.substring(start, i)));
    }
  }
  return [
    for (var i = 0; i < cells.length; i += columnCount)
      cells.sublist(i, (i + columnCount).clamp(0, cells.length)),
  ];
}

/// The lines of [markup] as the page shows them: a point where the page has
/// a list, a box where it has a task, and the signs that it shows as signs.
List<LookLine> lookOf(String markup) {
  final table = RegExp(r'^\s*#table\(').firstMatch(markup);
  if (table != null) {
    return [LookLine(LookKind.table, cells: _cells(markup))];
  }
  final lines = <LookLine>[];
  var number = 0;
  for (final line in markup.split('\n')) {
    if (line.trim().isEmpty || _setUp.hasMatch(line)) continue;
    final sign = RegExp(r'^(\s*)([-+]|=+)\s+').firstMatch(line);
    final depth = (sign?[1] ?? '').length ~/ 2;
    final rest = line.substring(sign?.end ?? 0).trim();
    final task = RegExp(
      r'^#\w+\.task\(.*?\btext:\s*"((?:\\.|[^"\\])*)"(.*)$',
    ).firstMatch(rest);
    if (task != null) {
      lines.add(
        LookLine(
          task[2]!.contains('"done"') ? LookKind.done : LookKind.task,
          depth: depth,
          spans: _spans(task[1]!),
        ),
      );
      continue;
    }
    final spans = _spans(rest);
    if (spans.every((s) => s.text.trim().isEmpty)) continue;
    number = sign?[2] == '+' ? number + 1 : 0;
    lines.add(
      LookLine(
        switch (sign?[2]) {
          null => LookKind.text,
          '-' => LookKind.bullet,
          '+' => LookKind.number,
          _ => LookKind.heading,
        },
        depth: depth,
        number: number,
        spans: spans,
      ),
    );
  }
  return lines;
}

/// Lines of a page drawn small, as the page shows them. [gone] draws them
/// crossed out, [quiet] as the lines around.
class HealLook extends StatelessWidget {
  const HealLook(
    this.markup, {
    super.key,
    this.gone = false,
    this.quiet = false,
  });
  final String markup;
  final bool gone, quiet;

  /// A long table or list shows its start.
  static const _most = 6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = theme.textTheme.bodyMedium!.copyWith(
      color: gone || quiet ? scheme.onSurfaceVariant : scheme.onSurface,
      decoration: gone ? TextDecoration.lineThrough : null,
    );
    TextStyle look(LookSpan span) {
      final live = span.link && !gone && !quiet;
      return TextStyle(
        fontWeight: span.bold ? FontWeight.bold : null,
        color: live ? scheme.primary : null,
        decoration: live ? TextDecoration.underline : null,
      );
    }

    Text words(List<LookSpan> spans, {TextStyle? style, int maxLines = 4}) =>
        Text.rich(
          TextSpan(
            children: spans.length < 2
                ? null
                : [
                    for (final span in spans)
                      TextSpan(text: span.text, style: look(span)),
                  ],
            text: spans.length == 1 ? spans.single.text : null,
          ),
          style: spans.length == 1
              ? (style ?? base).merge(look(spans.single))
              : style ?? base,
          maxLines: quiet ? 1 : maxLines,
          overflow: TextOverflow.ellipsis,
        );
    Widget row(LookLine line) {
      final Widget? sign = switch (line.kind) {
        LookKind.bullet => Text('•', style: base),
        LookKind.number => Text('${line.number}.', style: base),
        LookKind.task || LookKind.done => Icon(
          line.kind == LookKind.done
              ? Icons.check_box
              : Icons.check_box_outline_blank,
          size: kIconDense,
          color: base.color,
        ),
        _ => null,
      };
      return Padding(
        padding: EdgeInsetsDirectional.only(start: kSpace16 * line.depth),
        child: sign == null
            ? words(
                line.spans,
                style: line.kind == LookKind.heading
                    ? theme.textTheme.titleMedium!.copyWith(
                        color: base.color,
                        decoration: base.decoration,
                      )
                    : null,
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: kSpace8,
                children: [
                  sign,
                  Expanded(child: words(line.spans)),
                ],
              ),
      );
    }

    final lines = lookOf(markup);
    final rows = lines.firstOrNull?.cells ?? const [];
    final left = (rows.isEmpty ? lines.length : rows.length) - _most;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (rows.isNotEmpty)
          Table(
            border: TableBorder.all(color: scheme.outlineVariant),
            children: [
              for (final cells in rows.take(_most))
                TableRow(
                  children: [
                    for (var i = 0; i < rows.first.length; i++)
                      Padding(
                        padding: const EdgeInsets.all(kSpace4),
                        child: words(
                          i < cells.length ? cells[i] : const [],
                          maxLines: 2,
                        ),
                      ),
                  ],
                ),
            ],
          )
        else
          for (final line in lines.take(_most)) row(line),
        if (left > 0)
          Text(
            left == 1 ? 'and 1 more line' : 'and $left more lines',
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }
}
