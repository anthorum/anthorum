import 'dart:math' as math;

import '../board_source.dart';
import 'flowchart.dart';

const _number = r'[+-]?(?:\d+(?:\.\d*)?|\.\d+)';
const _palette = [
  '31556b',
  '9db8c2',
  '597863',
  'd4c593',
  '826079',
  'b5a6bf',
  'a47148',
  'dedbd2',
];

String _label(String value) {
  var s = value.trim();
  if (s.startsWith('"') && s.endsWith('"') && s.length >= 2) {
    s = s.substring(1, s.length - 1).replaceAll(r'\"', '"');
  }
  for (final entry in {
    '<br>': '\n',
    '<br/>': '\n',
    r'\n': '\n',
    '#quot;': '"',
    '#lt;': '<',
    '#gt;': '>',
    '#amp;': '&',
    '#59;': ';',
  }.entries) {
    s = s.replaceAll(entry.key, entry.value);
  }
  return s;
}

String _n(num v) => v.toStringAsFixed(5);

/// A number as a person writes it: `100`, `9.5`, `0.25`.
String _value(num v) {
  final s = v.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
  return s == '-0' ? '0' : s;
}

/// Lines cross the bars, so they have strong colours of their own.
const _lineColors = ['c4551a', '111111', '8a1f5c', '1f6f8b'];

String _color(int i) => 'rgb("#${_palette[i % 8]}")';

/// Drawn about as wide as a phone page, so its text stays near full size there.
class _Canvas {
  final source = StringBuffer();
  double width = 376;
  void put(num x, num y, String body) => source.writeln(
    'place(top + left, dx: ${_n(x)}pt, dy: ${_n(y)}pt, $body)',
  );
  void text(num x, num y, String s, {num? width}) => put(
    x,
    y,
    'block(width: ${_n(width ?? this.width - 20)}pt, text(size: 11pt, fill: black, ${typstStringLiteral(s)}))',
  );

  /// Text with its middle at [x] (or its right end, with [align] `right`).
  void label(
    num x,
    num y,
    String s, {
    num width = 60,
    String align = 'center',
  }) => put(
    x - (align == 'right' ? width : width / 2),
    y,
    'block(width: ${_n(width)}pt, align($align, text(size: 11pt, fill: black, ${typstStringLiteral(s)})))',
  );
  void line(
    num x,
    num y,
    num dx,
    num dy, {
    String color = 'black',
    double thickness = 0.8,
  }) => put(
    x,
    y,
    'line(end: (${_n(dx)}pt, ${_n(dy)}pt), stroke: (paint: $color, thickness: ${thickness}pt))',
  );
  void rect(num x, num y, num w, num h, String color) => put(
    x,
    y,
    'rect(width: ${_n(w)}pt, height: ${_n(h)}pt, fill: $color, stroke: 0.4pt + black)',
  );
  String finish(num height) =>
      '#block(width: 100%, breakable: false, fill: white)[#context layout(size => { let ratio = calc.min(1, size.width / ${_n(width)}pt); pad(left: (size.width - ratio * ${_n(width)}pt) / 2, scale(x: ratio * 100%, y: ratio * 100%, reflow: true, origin: top + left, block(width: ${_n(width)}pt, height: ${_n(height)}pt, {\n$source\n}))) })]';
}

class _Series {
  final String kind, name;
  final List<double> values;
  final int line;
  final String original;
  _Series(this.kind, this.name, this.values, this.line, this.original);
}

/// Self-contained, unsplittable Typst chart; note text is always a string.
String mermaidChartTypst(String text, {String title = ''}) {
  final lines = text.split('\n');
  var kind = '', horizontal = false, showData = false;
  var xt = '', yt = '';
  List<String>? categories;
  (double, double)? xr, yr;
  final slices = <(String, double)>[];
  final series = <_Series>[];
  void fail(int i) => throw MermaidParseError(i + 1, lines[i].trim());
  for (var i = 0; i < lines.length; i++) {
    var s = lines[i].trim();
    if (s.isEmpty || s.startsWith('%%')) continue;
    if (s.endsWith(';')) s = s.substring(0, s.length - 1).trimRight();
    if (RegExp(
      r'^(style|classDef|class|click|linkStyle|accTitle|accDescr)\b|^:::',
    ).hasMatch(s)) {
      continue;
    }
    if (kind.isEmpty) {
      final h = RegExp(r'^(pie|xychart(?:-beta)?)(?:\s+(.*))?$').firstMatch(s);
      if (h == null) fail(i);
      kind = h!.group(1)!;
      s = h.group(2) ?? '';
      if (kind == 'pie' && s.startsWith('showData')) {
        showData = true;
        s = s.substring(8).trim();
      } else if (kind != 'pie' && s == 'horizontal') {
        horizontal = true;
        s = '';
      }
      if (s.isEmpty) continue;
    }
    if (s.startsWith('title ')) {
      title = _label(s.substring(6));
      continue;
    }
    if (kind == 'pie') {
      final m = RegExp(
        '^("(?:[^"\\\\]|\\\\.)*")\\s*:\\s*($_number)\$',
      ).firstMatch(s);
      if (m == null) fail(i);
      final v = double.parse(m!.group(2)!);
      if (!v.isFinite || v <= 0) fail(i);
      slices.add((_label(m.group(1)!), v));
      continue;
    }
    final axis = RegExp(r'^([xy])-axis(?:\s+(.*))?$').firstMatch(s);
    if (axis != null) {
      final body = axis.group(2) ?? '';
      final list = RegExp(r'^(.*?)\[(.*)\]$').firstMatch(body);
      final range = RegExp(
        '^(.*?)($_number)\\s*-->\\s*($_number)\$',
      ).firstMatch(body);
      var name = body;
      (double, double)? bounds;
      if (list != null) {
        if (axis.group(1) != 'x') fail(i);
        name = list.group(1)!;
        categories = _items(list.group(2)!, () => fail(i)).map(_label).toList();
      } else if (range != null) {
        name = range.group(1)!;
        bounds = (double.parse(range.group(2)!), double.parse(range.group(3)!));
        if (!bounds.$1.isFinite ||
            !bounds.$2.isFinite ||
            bounds.$1 >= bounds.$2) {
          fail(i);
        }
      } else if (body.contains('[') || body.contains('-->')) {
        fail(i);
      }
      if (axis.group(1) == 'x') {
        xt = _label(name);
        xr = bounds;
      } else {
        yt = _label(name);
        yr = bounds;
      }
      continue;
    }
    final m = RegExp(r'^(bar|line)\s+(.*?)\[(.*)\]$').firstMatch(s);
    if (m == null) fail(i);
    final values = <double>[];
    for (final item in _items(m!.group(3)!, () => fail(i))) {
      if (!RegExp('^$_number\$').hasMatch(item)) fail(i);
      final v = double.parse(item);
      if (!v.isFinite) fail(i);
      values.add(v);
    }
    series.add(
      _Series(m.group(1)!, _label(m.group(2)!), values, i + 1, lines[i].trim()),
    );
  }
  final c = _Canvas();
  final titleHeight = title.isEmpty
      ? 10.0
      : 18.0 + title.length / 36 * 15 + '\n'.allMatches(title).length * 15;
  String finish(num height) {
    if (title.isNotEmpty) {
      c.put(
        0,
        2,
        'block(width: ${_n(c.width)}pt, align(center, text(size: 13pt, weight: "bold", fill: black, ${typstStringLiteral(title)})))',
      );
    }
    return c.finish(height);
  }

  if (kind == 'pie') {
    if (slices.isEmpty) {
      throw MermaidParseError(lines.length, lines.last.trim());
    }
    final total = slices.fold(0.0, (a, b) => a + b.$2);
    if (!total.isFinite) {
      throw MermaidParseError(lines.length, lines.last.trim());
    }
    var angle = -math.pi / 2;
    for (var i = 0; i < slices.length; i++) {
      final sweep = slices[i].$2 / total * 2 * math.pi;
      if (slices.length == 1) {
        c.put(
          4,
          titleHeight + 10,
          'circle(radius: 80pt, fill: ${_color(i)}, stroke: 0.5pt + black)',
        );
      } else {
        final steps = math.max(1, (sweep * 100).ceil());
        final points = <String>['(84pt, ${_n(titleHeight + 90)}pt)'];
        for (var j = 0; j <= steps; j++) {
          final a = angle + sweep * j / steps;
          points.add(
            '(${_n(84 + 80 * math.cos(a))}pt, ${_n(titleHeight + 90 + 80 * math.sin(a))}pt)',
          );
        }
        c.put(
          0,
          0,
          'polygon(${points.join(', ')}, fill: ${_color(i)}, stroke: 0.3pt + white)',
        );
      }
      if (sweep >= math.pi / 6) {
        final mid = angle + sweep / 2;
        c.put(
          84 + 54 * math.cos(mid) - 18,
          titleHeight + 90 + 54 * math.sin(mid) - 6,
          'box(fill: white, inset: 2pt, text(size: 9pt, fill: black, ${typstStringLiteral('${(sweep / (2 * math.pi) * 100).toStringAsFixed(1)}%')}))',
        );
      }
      angle += sweep;
    }
    var y = titleHeight + math.max(10.0, 90 - slices.length * 9.0);
    for (var i = 0; i < slices.length; i++) {
      c.rect(180, y, 10, 10, _color(i));
      final percent = (slices[i].$2 / total * 100).toStringAsFixed(1);
      final label =
          '${slices[i].$1}: $percent%${showData ? ' (${_value(slices[i].$2)})' : ''}';
      c.text(196, y, label, width: 180);
      y +=
          18 +
          (label.length / 28).floor() * 14 +
          '\n'.allMatches(label).length * 14;
    }
    return finish(math.max(y + 8, titleHeight + 180));
  }
  if (series.isEmpty) throw MermaidParseError(lines.length, lines.last.trim());
  final count = categories?.length ?? series.first.values.length;
  for (final s in series) {
    if (s.values.length != count) throw MermaidParseError(s.line, s.original);
  }
  final values = series.expand((s) => s.values);
  var lo = math.min(0.0, values.reduce(math.min));
  var hi = math.max(0.0, values.reduce(math.max));
  if (lo == hi) hi = lo + 1;
  final rawStep = (hi - lo) / 5;
  final power = math
      .pow(10, (math.log(rawStep) / math.ln10).floor())
      .toDouble();
  final step = [1, 2, 5, 10].firstWhere((v) => v * power >= rawStep) * power;
  lo = yr?.$1 ?? (lo / step).floor() * step;
  hi = yr?.$2 ?? (hi / step).ceil() * step;
  // Include zero even for explicit positive-only ranges: bars start at zero.
  if (series.any((s) => s.kind == 'bar')) {
    lo = math.min(lo, 0);
    hi = math.max(hi, 0);
  }
  for (final s in series) {
    if (s.values.any((v) => v < lo || v > hi)) {
      throw MermaidParseError(s.line, s.original);
    }
  }
  final labels =
      categories ??
      List.generate(
        count,
        (i) => xr == null
            ? '${i + 1}'
            : _value(
                xr.$1 + (xr.$2 - xr.$1) * (count == 1 ? 0 : i / (count - 1)),
              ),
      );
  final top = titleHeight + 25;
  final rowHeight = labels
      .map(
        (s) =>
            16.0 + (s.length / 13).ceil() * 14 + '\n'.allMatches(s).length * 14,
      )
      .reduce(math.max);
  final plotHeight = horizontal ? math.max(220.0, count * rowHeight) : 220.0;
  final ticks = <double>[];
  if (yr == null) {
    for (var v = lo; v <= hi + step / 100; v += step) {
      ticks.add(v);
    }
  } else {
    for (var t = 0; t <= 5; t++) {
      ticks.add(lo + (hi - lo) * t / 5);
    }
  }
  // Names of horizontal bars need room; upright ones only their numbers.
  final left = horizontal
      ? 110.0
      : 14 + 6.5 * ticks.map((v) => _value(v).length).reduce(math.max);
  final width = c.width - left - 16;
  double valuePosition(double v) => (v - lo) / (hi - lo);
  (double, double) point(int i, double v) => horizontal
      ? (left + valuePosition(v) * width, top + (i + .5) / count * plotHeight)
      : (
          left + (i + .5) / count * width,
          top + (1 - valuePosition(v)) * plotHeight,
        );
  for (final v in ticks) {
    final fraction = valuePosition(v);
    if (horizontal) {
      final x = left + fraction * width;
      c.line(x, top, 0, plotHeight, color: 'rgb("#dddddd")');
      c.label(x, top + plotHeight + 4, _value(v));
    } else {
      final y = top + (1 - fraction) * plotHeight;
      c.line(left, y, width, 0, color: 'rgb("#dddddd")');
      c.label(left - 6, y - 5, _value(v), width: left - 6, align: 'right');
    }
  }
  final bars = series.where((s) => s.kind == 'bar').length;
  var barIndex = 0;
  var lineIndex = 0;
  final colors = [
    for (final s in series)
      s.kind == 'bar'
          ? _color(barIndex++)
          : 'rgb("#${_lineColors[lineIndex++ % _lineColors.length]}")',
  ];
  barIndex = 0;
  for (var k = 0; k < series.length; k++) {
    final s = series[k];
    final color = colors[k];
    for (var i = 0; i < count; i++) {
      final p = point(i, s.values[i]);
      if (s.kind == 'bar') {
        final z = point(i, 0);
        final band = (horizontal ? plotHeight : width) / count * .75 / bars;
        final offset = (barIndex - bars / 2) * band;
        if (horizontal) {
          c.rect(
            math.min(z.$1, p.$1),
            p.$2 + offset,
            (p.$1 - z.$1).abs(),
            band,
            color,
          );
        } else {
          c.rect(
            p.$1 + offset,
            math.min(z.$2, p.$2),
            band,
            (p.$2 - z.$2).abs(),
            color,
          );
        }
      } else {
        c.put(
          p.$1 - 2.5,
          p.$2 - 2.5,
          'circle(radius: 2.5pt, fill: $color, stroke: none)',
        );
        if (i > 0) {
          final a = point(i - 1, s.values[i - 1]);
          c.line(
            a.$1,
            a.$2,
            p.$1 - a.$1,
            p.$2 - a.$2,
            color: color,
            thickness: 1.6,
          );
        }
      }
    }
    if (s.kind == 'bar') barIndex++;
  }
  var bottom = top + plotHeight + 28;
  // Names stand under their bars while they fit, about 6 pt a letter.
  final fits = labels.every(
    (s) => !s.contains('\n') && s.length * 6 + 4 <= width / count,
  );
  if (fits && !horizontal) bottom -= 6;
  final above = horizontal ? xt : yt;
  if (above.isNotEmpty) c.text(4, top - 22, above);
  for (var i = 0; i < count; i++) {
    if (horizontal) {
      c.text(4, top + (i + .5) / count * plotHeight - 5, labels[i], width: 100);
    } else {
      if (fits) {
        c.label(
          left + (i + .5) / count * width,
          top + plotHeight + 4,
          labels[i],
          width: width / count,
        );
        continue;
      }
      // A numbered key below the plot avoids collisions even for long names.
      c.text(
        left + (i + .5) / count * width - 4,
        top + plotHeight + 3,
        '${i + 1}',
        width: width / count,
      );
      final label = '${i + 1}: ${labels[i]}';
      c.text(10, bottom, label);
      bottom +=
          17 +
          (label.length / 45).floor() * 14 +
          '\n'.allMatches(label).length * 14;
    }
  }
  // The names of the axes: one above the plot, one below it.
  final below = horizontal ? yt : xt;
  if (below.isNotEmpty) {
    c.label(left + width / 2, bottom, below, width: width);
    bottom += 18 + (below.length / 36).floor() * 14;
  }
  for (var k = 0; k < series.length; k++) {
    if (series[k].name.isNotEmpty) {
      c.rect(left, bottom, 10, 10, colors[k]);
      c.text(left + 18, bottom, series[k].name, width: width - 20);
      bottom += 18 + (series[k].name.length / 36).floor() * 14;
    }
  }
  return finish(bottom + 10);
}

List<String> _items(String s, void Function() fail) {
  final result = <String>[];
  var start = 0, quoted = false, escaped = false;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (ch == '"' && !escaped) quoted = !quoted;
    if (ch == ',' && !quoted) {
      result.add(s.substring(start, i).trim());
      start = i + 1;
    }
    escaped = ch == r'\' && !escaped;
  }
  result.add(s.substring(start).trim());
  if (quoted || result.any((v) => v.isEmpty)) fail();
  return result;
}
