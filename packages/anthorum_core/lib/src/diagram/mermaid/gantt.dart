import 'dart:math' as math;

import '../../board.dart';
import 'flowchart.dart';
import 'text.dart';

const _done = '#9e9e9e';
const _active = '#4fc3f7';
const _crit = '#c62828';
const _blue = '#1e66c8';

// Times are UTC, so a day is always 24 hours.
const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];
const _weekdays = [
  'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', //
  'sunday',
];

class _Task {
  _Task(this.line, this.text, this.name, this.section);
  final int line;
  final String text, name;
  final int section;
  final tags = <String>{};
  String? id, startSpec;
  late String endSpec;
  _Task? previous;
  DateTime? start, end;
}

/// A source line without its end spaces and trailing `;` (an entity's stays).
String mermaidStatement(String line) {
  var s = line.trim();
  final entity = RegExp(r'#(?:quot|lt|gt|amp|apos|nbsp|\d{1,7});$');
  while (s.endsWith(';') && !entity.hasMatch(s)) {
    s = s.substring(0, s.length - 1).trimRight();
  }
  return s;
}

/// A label as drawn: quotes off, breaks as [br], entities as characters.
String mermaidPlainText(String label, {String br = ' '}) {
  var t = label.trim();
  if (t.length > 1 && t.startsWith('"') && t.endsWith('"')) {
    t = t.substring(1, t.length - 1);
  }
  return mermaidDecode(t, br: br);
}

/// Reads [value] in a dayjs-like [format]; null when it does not fit.
DateTime? _parseDate(String value, String format) {
  if (format == 'X' || format == 'x') {
    final n = num.tryParse(value);
    if (n == null || n.abs() > 4e12) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      (format == 'X' ? n * 1000 : n).round(),
      isUtc: true,
    );
  }
  final tokens = RegExp(r'YYYY|YY|MM|M|DD|D|HH|H|mm|m|ss|s');
  final keys = <String>[];
  final pattern = StringBuffer('^');
  var last = 0;
  for (final m in tokens.allMatches(format)) {
    pattern.write(RegExp.escape(format.substring(last, m.start)));
    final token = m[0]!;
    keys.add(token[0]);
    pattern.write(switch (token) {
      'YYYY' => r'(\d{4})',
      'YY' => r'(\d{2})',
      _ => token.length == 2 ? r'(\d{2})' : r'(\d{1,2})',
    });
    last = m.end;
  }
  pattern.write('${RegExp.escape(format.substring(last))}\$');
  final match = RegExp(pattern.toString()).firstMatch(value);
  if (match == null || keys.isEmpty) return null;
  final v = {'Y': 2000, 'M': 1, 'D': 1, 'H': 0, 'm': 0, 's': 0};
  for (var i = 0; i < keys.length; i++) {
    var n = int.parse(match[i + 1]!);
    if (keys[i] == 'Y' && match[i + 1]!.length == 2) n += 2000;
    v[keys[i]] = n;
  }
  final date = DateTime.utc(
    v['Y']!,
    v['M']!,
    v['D']!,
    v['H']!,
    v['m']!,
    v['s']!,
  );
  // 30 February would roll over into March, 12:99 into 13:39.
  return date.month == v['M'] &&
          date.day == v['D'] &&
          date.hour == v['H'] &&
          date.minute == v['m'] &&
          date.second == v['s']
      ? date
      : null;
}

DateTime _addMonths(DateTime d, int months) {
  final first = DateTime.utc(d.year, d.month + months);
  final days = DateTime.utc(first.year, first.month + 1, 0).day;
  return DateTime.utc(
    first.year,
    first.month,
    math.min(d.day, days),
    d.hour,
    d.minute,
    d.second,
    d.millisecond,
  );
}

final _duration = RegExp(r'^(\d+(?:\.\d+)?)(ms|s|m|h|d|w|M|y)$');

DateTime? _addDuration(DateTime from, String spec) {
  final m = _duration.firstMatch(spec);
  if (m == null) return null;
  final n = double.parse(m[1]!);
  final ms = switch (m[2]!) {
    'ms' => 1,
    's' => 1000,
    'm' => 60000,
    'h' => 3600000,
    'd' => 86400000,
    'w' => 7 * 86400000,
    _ => 0,
  };
  // The limit is on the time, not the number (30 days are 2592000 seconds):
  // 100000 days, or 100000 months or years. Longer would overflow DateTime.
  if (ms > 0 ? n * ms > 100000 * 86400000 : n > 100000) return null;
  if (ms > 0) return from.add(Duration(milliseconds: (n * ms).round()));
  if (n != n.roundToDouble()) return null;
  return _addMonths(from, n.round() * (m[2] == 'y' ? 12 : 1));
}

/// A date in a d3 `axisFormat` (`%Y-%m-%d`, `%b %d`, ...).
String _format(DateTime d, String format) {
  String two(int n) => '$n'.padLeft(2, '0');
  final day = _weekdays[d.weekday - 1];
  final dayName = day[0].toUpperCase() + day.substring(1);
  final ofYear = d.difference(DateTime.utc(d.year)).inDays + 1;
  return format.replaceAllMapped(RegExp(r'%(-?)([a-zA-Z%])'), (m) {
    final short = m[1] == '-';
    String n(int v) => short ? '$v' : two(v);
    return switch (m[2]!) {
      'Y' => '${d.year}',
      'y' => two(d.year % 100),
      'm' => n(d.month),
      'd' => n(d.day),
      'e' => '${d.day}',
      'H' => n(d.hour),
      'I' => n((d.hour + 11) % 12 + 1),
      'M' => n(d.minute),
      'S' => n(d.second),
      'p' => d.hour < 12 ? 'AM' : 'PM',
      'b' => _months[d.month - 1].substring(0, 3),
      'B' => _months[d.month - 1],
      'a' => dayName.substring(0, 3),
      'A' => dayName,
      'j' => '$ofYear'.padLeft(3, '0'),
      // Week of the year, Sunday (U) or Monday (W) first.
      'U' => two((ofYear + 6 - d.weekday % 7) ~/ 7),
      'W' => two((ofYear + 6 - (d.weekday - 1)) ~/ 7),
      '%' => '%',
      _ => m[0]!,
    };
  });
}

typedef _Step = ({int n, String unit});

DateTime _floor(DateTime d, _Step step) => switch (step.unit) {
  'year' => DateTime.utc(d.year - d.year % step.n),
  'month' => DateTime.utc(d.year, d.month - (d.month - 1) % step.n),
  'week' => DateTime.utc(d.year, d.month, d.day - (d.weekday - 1)),
  'day' => DateTime.utc(d.year, d.month, d.day),
  _ => DateTime.fromMillisecondsSinceEpoch(
    d.millisecondsSinceEpoch -
        d.millisecondsSinceEpoch % (step.n * _unitMs[step.unit]!),
    isUtc: true,
  ),
};

const _unitMs = {
  'millisecond': 1,
  'second': 1000,
  'minute': 60000,
  'hour': 3600000,
};

DateTime _next(DateTime d, _Step step) => switch (step.unit) {
  'year' => DateTime.utc(d.year + step.n),
  'month' => _addMonths(d, step.n),
  'week' => d.add(Duration(days: 7 * step.n)),
  'day' => d.add(Duration(days: step.n)),
  _ => d.add(Duration(milliseconds: step.n * _unitMs[step.unit]!)),
};

/// Tick times from at or before [from] to at or after [to].
List<DateTime> _ticks(DateTime from, DateTime to, _Step step) {
  final ticks = [_floor(from, step)];
  while (ticks.last.isBefore(to) && ticks.length <= 200) {
    ticks.add(_next(ticks.last, step));
  }
  return ticks;
}

/// The finest round step that gives at most 12 ticks.
_Step _autoStep(DateTime from, DateTime to) {
  const steps = <_Step>[
    (n: 1, unit: 'second'),
    (n: 5, unit: 'second'),
    (n: 15, unit: 'second'),
    (n: 30, unit: 'second'),
    (n: 1, unit: 'minute'),
    (n: 5, unit: 'minute'),
    (n: 15, unit: 'minute'),
    (n: 30, unit: 'minute'),
    (n: 1, unit: 'hour'),
    (n: 2, unit: 'hour'),
    (n: 3, unit: 'hour'),
    (n: 6, unit: 'hour'),
    (n: 12, unit: 'hour'),
    (n: 1, unit: 'day'),
    (n: 2, unit: 'day'),
    (n: 1, unit: 'week'),
    (n: 2, unit: 'week'),
    (n: 1, unit: 'month'),
    (n: 2, unit: 'month'),
    (n: 3, unit: 'month'),
    (n: 6, unit: 'month'),
    (n: 1, unit: 'year'),
    (n: 2, unit: 'year'),
    (n: 5, unit: 'year'),
    (n: 10, unit: 'year'),
    (n: 20, unit: 'year'),
    (n: 50, unit: 'year'),
    (n: 100, unit: 'year'),
  ];
  final span = to.difference(from).inMilliseconds;
  for (final step in steps) {
    final size =
        step.n *
        switch (step.unit) {
          'year' => 365 * 86400000,
          'month' => 30 * 86400000,
          'week' => 7 * 86400000,
          'day' => 86400000,
          _ => _unitMs[step.unit]!,
        };
    if (span / size > 12) continue;
    if (_ticks(from, to, step).length <= 12) return step;
  }
  return steps.last;
}

/// A plan with bars on a time axis (`gantt`) as a board.
Board mermaidGanttBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  final lines = text.split('\n');
  var format = 'YYYY-MM-DD';
  String? axisFormat, ownTitle;
  _Step? interval;
  var weekendStart = DateTime.saturday;
  final excludedDays = <int>{};
  final excludedDates = <String>{};
  // Dates are read after all lines, so dateFormat may come later.
  final excludes = <(int, String, String)>[];
  final sections = <String>[];
  final tasks = <_Task>[];
  final byId = <String, _Task>{};
  var header = false;

  for (var i = 0; i < lines.length; i++) {
    final line = mermaidStatement(lines[i]);
    if (line.isEmpty || line.startsWith('%%')) continue;
    MermaidParseError bad() => MermaidParseError(i + 1, lines[i].trim());
    if (!header) {
      if (line != 'gantt') throw bad();
      header = true;
      continue;
    }
    final space = line.indexOf(RegExp(r'\s'));
    final word = space < 0 ? line : line.substring(0, space);
    final rest = space < 0 ? '' : line.substring(space).trim();
    if (RegExp(r'^acc(Title|Descr)\b').hasMatch(line)) {
      if (line.startsWith('accDescr') && line.endsWith('{')) {
        while (i + 1 < lines.length && !lines[i].contains('}')) {
          i++;
        }
      }
      continue;
    }
    // These may hold a colon; any other line with one is a task.
    final statement =
        !line.contains(':') ||
        const {
          'title',
          'dateFormat',
          'axisFormat',
          'todayMarker',
          'section',
          'click',
          'style',
          'classDef',
          'linkStyle',
        }.contains(word);
    if (statement) {
      switch (word) {
        case 'title' when rest.isNotEmpty:
          ownTitle = mermaidPlainText(rest);
        case 'dateFormat' when rest.isNotEmpty:
          format = rest;
        case 'axisFormat' when rest.isNotEmpty:
          axisFormat = rest;
        case 'tickInterval':
          final m = RegExp(
            r'^([1-9]\d{0,4})(millisecond|second|minute|hour|day|week|month|year)s?$',
          ).firstMatch(rest);
          if (m == null) throw bad();
          interval = (n: int.parse(m[1]!), unit: m[2]!);
        case 'excludes' when rest.isNotEmpty:
          excludes.add((i + 1, lines[i].trim(), rest));
        case 'weekend' when rest == 'friday' || rest == 'saturday':
          weekendStart = rest == 'friday' ? DateTime.friday : DateTime.saturday;
        // Week ticks always start on Monday here.
        case 'weekday' when _weekdays.contains(rest):
        case 'todayMarker':
        case 'topAxis' when rest.isEmpty:
        case 'click' || 'style' || 'classDef' || 'linkStyle':
          break;
        case 'section' when rest.isNotEmpty:
          sections.add(mermaidPlainText(rest));
        default:
          throw bad();
      }
      continue;
    }

    final colon = line.indexOf(':');
    final name = mermaidPlainText(line.substring(0, colon));
    if (name.isEmpty) throw bad();
    final task = _Task(i + 1, lines[i].trim(), name, sections.length - 1);
    final parts = [
      for (final p in line.substring(colon + 1).split(',')) p.trim(),
    ];
    while (parts.isNotEmpty &&
        const {
          'done',
          'active',
          'crit',
          'milestone',
          'vert',
        }.contains(parts.first)) {
      task.tags.add(parts.removeAt(0));
    }
    if (parts.isEmpty || parts.length > 3 || parts.any((p) => p.isEmpty)) {
      throw bad();
    }
    if (parts.length == 3) task.id = parts.removeAt(0);
    if (parts.length == 2) task.startSpec = parts.removeAt(0);
    task.endSpec = parts.single;
    task.previous = tasks.isEmpty ? null : tasks.last;
    if (task.id != null) {
      if (byId.containsKey(task.id)) throw bad();
      byId[task.id!] = task;
    }
    tasks.add(task);
  }
  for (final (number, source, value) in excludes) {
    for (final item in value.split(RegExp(r'[,\s]+'))) {
      if (item.isEmpty) continue;
      final lower = item.toLowerCase();
      if (lower == 'weekends') {
        excludedDays.add(-1);
      } else if (_weekdays.contains(lower)) {
        excludedDays.add(_weekdays.indexOf(lower) + 1);
      } else {
        final date = _parseDate(item, format) ?? _parseDate(item, 'YYYY-MM-DD');
        if (date == null) throw MermaidParseError(number, source);
        excludedDates.add(_format(date, '%Y-%m-%d'));
      }
    }
  }
  if (tasks.isEmpty) throw const MermaidParseError(1, 'gantt', 'empty');
  if (excludedDays.remove(-1)) {
    excludedDays.addAll([weekendStart, weekendStart % 7 + 1]);
  }
  if (excludedDays.length == 7) {
    final (number, source, _) = excludes.first;
    throw MermaidParseError(number, source);
  }
  bool excluded(DateTime d) =>
      excludedDays.contains(d.weekday) ||
      excludedDates.isNotEmpty &&
          excludedDates.contains(_format(d, '%Y-%m-%d'));

  /// As Mermaid does it: every excluded day met on the way moves the end.
  DateTime stretch(_Task t, DateTime start, DateTime end) {
    if (excludedDays.isEmpty && excludedDates.isEmpty) return end;
    var day = start.add(const Duration(days: 1));
    var result = end;
    var steps = 0;
    while (!day.isAfter(result)) {
      if (excluded(day)) result = result.add(const Duration(days: 1));
      day = day.add(const Duration(days: 1));
      if (++steps > 100000) throw MermaidParseError(t.line, t.text);
    }
    return result;
  }

  // Tasks may point forwards (`until`, `after`), so resolve on demand.
  final open = <(_Task, bool)>{};
  late DateTime Function(_Task) endOf;
  DateTime startOf(_Task t) {
    if (t.start case final s?) return s;
    MermaidParseError bad() => MermaidParseError(t.line, t.text);
    if (!open.add((t, false)) || open.length > 2000) throw bad();
    final spec = t.startSpec;
    DateTime? start;
    if (spec == null) {
      if (t.previous case final p?) {
        start = endOf(p);
      } else if (t.tags.contains('vert') || t.tags.contains('milestone')) {
        start = _parseDate(t.endSpec, format);
      }
    } else if (spec.startsWith('after ')) {
      for (final ref in spec.substring(6).trim().split(RegExp(r'\s+'))) {
        final other = byId[ref];
        if (other == null) throw bad();
        final end = endOf(other);
        if (start == null || end.isAfter(start)) start = end;
      }
    } else {
      start = _parseDate(spec, format);
    }
    if (start == null) throw bad();
    open.remove((t, false));
    return t.start = start;
  }

  endOf = (t) {
    if (t.end case final e?) return e;
    MermaidParseError bad() => MermaidParseError(t.line, t.text);
    if (!open.add((t, true)) || open.length > 2000) throw bad();
    final start = startOf(t);
    DateTime? end;
    final spec = t.endSpec;
    if (spec.startsWith('until ')) {
      for (final ref in spec.substring(6).trim().split(RegExp(r'\s+'))) {
        final other = byId[ref];
        if (other == null) throw bad();
        final s = startOf(other);
        if (end == null || s.isBefore(end)) end = s;
      }
    } else {
      end = _parseDate(spec, format);
      if (end == null) {
        end = _addDuration(start, spec);
        if (end != null) end = stretch(t, start, end);
      }
    }
    if (end == null || end.isBefore(start)) throw bad();
    open.remove((t, true));
    return t.end = end;
  };
  for (final t in tasks) {
    endOf(t);
  }

  // The time range and its ticks.
  bool isPoint(_Task t) =>
      t.tags.contains('milestone') || t.tags.contains('vert');
  DateTime at(_Task t) => t.tags.contains('milestone')
      ? t.start!.add(t.end!.difference(t.start!) ~/ 2)
      : t.start!;
  var from = at(tasks.first), to = from;
  for (final t in tasks) {
    final a = isPoint(t) ? at(t) : t.start!;
    final b = isPoint(t) ? a : t.end!;
    if (a.isBefore(from)) from = a;
    if (b.isAfter(to)) to = b;
  }
  if (!to.isAfter(from)) to = from.add(const Duration(days: 1));
  var step = interval ?? _autoStep(from, to);
  var ticks = _ticks(from, to, step);
  // A step too fine to read is replaced by one that fits.
  if (ticks.length > 60) ticks = _ticks(from, to, step = _autoStep(from, to));

  final pattern =
      axisFormat ??
      switch (step.unit) {
        'millisecond' || 'second' => '%H:%M:%S',
        'minute' ||
        'hour' => to.difference(from).inHours > 24 ? '%m-%d %H:%M' : '%H:%M',
        _ => '%Y-%m-%d',
      };
  final labels = [for (final t in ticks) _format(t, pattern)];
  double textWidth(String s) => 7.5 * s.length + 28;
  final labelW = labels.map(textWidth).reduce(math.max);

  const left = 32.0;
  // Narrow enough to print in one piece in the text of a page.
  const chart = 640.0;
  // Names beside a bar may use this much more before they go to its left.
  const limit = left + chart + 160;
  const rowH = 28.0;
  const pitch = 36.0;
  const header0 = 40.0;
  final first = ticks.first.millisecondsSinceEpoch;
  final span = ticks.last.millisecondsSinceEpoch - first;
  double xOf(DateTime d) =>
      left + chart * (d.millisecondsSinceEpoch - first) / span;

  // Verticals stay in the drawing's rows, so they are placed after the rows.
  final rows = [
    for (final t in tasks)
      if (!t.tags.contains('vert')) t,
  ];
  final cards = <BoardCard>[];
  final frames = <BoardFrame>[];
  final edges = <BoardEdge>[];
  final boxes = <(double, double, double, double)>[];
  var right = left + chart;
  var y = header0;
  var section = -1;
  double? frameTop;
  final framePlaces = <(int, double, double)>[];
  void closeFrame() {
    if (frameTop case final top?) {
      framePlaces.add((section, top, y));
      y += 16;
      frameTop = null;
    }
  }

  void card(
    String cardId,
    String type,
    String label,
    double x,
    double top,
    double w,
    double h, {
    String? color,
    String? frame,
    Map<String, Object?> extra = const {},
  }) {
    // Names and dates print without a box, level with the bar's own text.
    if (type == 'text') {
      (top, h, extra) = (top + 6, h - 8, const {'plain': true});
    }
    cards.add(
      BoardCard(
        id: cardId,
        type: type,
        text: label,
        x: x,
        y: top,
        w: w,
        h: h,
        color: color,
        frame: frame,
        extra: extra,
      ),
    );
    boxes.add((x, top, w, h));
    right = math.max(right, x + w);
  }

  double beside(double start, double end, double width) =>
      end + 8 + width > limit && start - 8 - width >= 16
      ? start - 8 - width
      : end + 8;

  for (var i = 0; i < rows.length; i++) {
    final t = rows[i];
    if (t.section != section) {
      closeFrame();
      section = t.section;
      if (section >= 0) {
        frameTop = y;
        y += 32;
      }
    }
    final frame = section < 0 ? null : 'section$section';
    final color = t.tags.contains('crit')
        ? _crit
        : t.tags.contains('done')
        ? _done
        : t.tags.contains('active')
        ? _active
        : _blue;
    if (t.tags.contains('milestone')) {
      const size = 28.0;
      final x = xOf(at(t)) - size / 2;
      card(
        't$i',
        'note',
        '',
        x,
        y,
        size,
        rowH,
        color: color,
        frame: frame,
        extra: {'shape': 'diamond'},
      );
      card(
        'n$i',
        'text',
        t.name,
        beside(x, x + size, textWidth(t.name)),
        y,
        textWidth(t.name),
        rowH,
        frame: frame,
      );
    } else {
      final x = xOf(t.start!);
      final w = math.max(8.0, xOf(t.end!) - x);
      final inside = textWidth(t.name) <= w;
      card(
        't$i',
        'note',
        inside ? t.name : '',
        x,
        y,
        w,
        rowH,
        color: color,
        frame: frame,
      );
      if (!inside) {
        card(
          'n$i',
          'text',
          t.name,
          beside(x, x + w, textWidth(t.name)),
          y,
          textWidth(t.name),
          rowH,
          frame: frame,
        );
      }
    }
    y += pitch;
  }
  closeFrame();

  final bottom = math.max(y, header0 + pitch);
  void vertical(String key, double x, String style) {
    // Lines break around cards and section titles instead of crossing them.
    final blocked = [
      for (final (bx, by, bw, bh) in boxes)
        if (by >= header0 && x > bx - 8 && x < bx + bw + 8) (by, by + bh),
      for (final (index, top, _) in framePlaces)
        if (x < 24 + 8.0 * sections[index].length) (top, top + 28),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    var top = header0 - 4;
    var piece = 0;
    void draw(double end) {
      if (end - top < 8) return;
      for (final (suffix, py) in [('a', top), ('b', end)]) {
        cards.add(
          BoardCard(
            id: '$key.$piece$suffix',
            type: 'point',
            x: x,
            y: py,
            w: 0,
            h: 0,
          ),
        );
      }
      edges.add(
        BoardEdge(
          id: 'e$key.$piece',
          from: '$key.${piece}a',
          to: '$key.${piece}b',
          extra: {'head': 'none', 'tail': 'none', 'style': style},
        ),
      );
      piece++;
    }

    for (final (a, b) in blocked) {
      // Points keep the 8 px gap to cards.
      draw(math.min(a - 8, bottom));
      top = math.max(top, b + 8);
    }
    draw(bottom);
  }

  // Vertical markers: a solid line with its name under the chart.
  var vertY = bottom + 8;
  var vertEnd = double.negativeInfinity;
  var v = 0;
  for (final t in tasks.where((t) => t.tags.contains('vert'))) {
    final x = xOf(t.start!);
    final w = textWidth(t.name);
    final start = math.max(left, x - w / 2);
    if (start < vertEnd + 8) vertY += pitch;
    vertical('v$v', x, 'solid');
    card('vl$v', 'text', t.name, start, vertY, w, rowH);
    vertEnd = start + w;
    v++;
  }

  // Axis: a label starts at its line, left out where it would touch the last.
  var labelEnd = double.negativeInfinity;
  for (var i = 0; i < ticks.length; i++) {
    final x = xOf(ticks[i]);
    vertical('g$i', x, 'dotted');
    if (x < labelEnd + 8) continue;
    card('a$i', 'text', labels[i], x, 0, labelW, rowH);
    labelEnd = x + labelW;
  }

  for (final (index, top, end) in framePlaces) {
    final name = sections[index];
    frames.add(
      BoardFrame(
        id: 'section$index',
        title: name,
        x: 0,
        y: top,
        w: math.max(right + 16, 8.0 * name.length + 32),
        h: end - top,
      ),
    );
  }

  return Board(
    id: id,
    title: title == 'Mermaid' && ownTitle != null ? ownTitle : title,
    layout: 'free',
    cards: cards,
    frames: frames,
    edges: edges,
  );
}
