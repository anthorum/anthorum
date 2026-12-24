import 'dart:math' as math;

import '../../board.dart';
import 'flowchart.dart';
import 'gantt.dart' show mermaidPlainText, mermaidStatement;

/// One colour per section, in turn.
const _colors = [
  '#1e66c8',
  '#2e7d32',
  '#ef6c00',
  '#7b1fa2',
  '#00838f',
  '#c62828',
];

// A colon splits, except inside a time (10:30) or an address (https://).
final _separator = RegExp(r':(?!\d|//)|(?<!\d):(?!//)');

typedef _Period = ({String text, List<String> events, int section});

/// Card size for [text], wrapped by words at about 9 px per letter.
(double, double) _size(String text) {
  final written = text.split('\n');
  final longest = written.fold(0, (n, l) => math.max(n, l.length));
  var w = (9.0 * longest + 24).clamp(120.0, 240.0);
  for (final word in text.split(RegExp(r'\s+'))) {
    w = math.max(w, 9.0 * word.length + 24);
  }
  final room = (w - 24) ~/ 9;
  var lines = 0;
  for (final line in written) {
    var used = 0;
    lines++;
    for (final word in line.split(' ')) {
      if (used > 0 && used + 1 + word.length > room) {
        lines++;
        used = word.length;
      } else {
        used += (used > 0 ? 1 : 0) + word.length;
      }
    }
  }
  return (w, lines == 1 ? 36 : 16.0 + 20 * lines);
}

/// A row of periods with their events (`timeline`) as a board.
Board mermaidTimelineBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  final lines = text.split('\n');
  final periods = <_Period>[];
  final sections = <String>[];
  String? ownTitle;
  var header = false;
  var vertical = false;

  for (var i = 0; i < lines.length; i++) {
    final line = mermaidStatement(lines[i]);
    if (line.isEmpty || line.startsWith('%%')) continue;
    MermaidParseError bad() => MermaidParseError(i + 1, lines[i].trim());
    if (!header) {
      final m = RegExp(r'^timeline(?:\s+(TD|LR))?$').firstMatch(line);
      if (m == null) throw bad();
      header = true;
      vertical = m[1] == 'TD';
      continue;
    }
    if (RegExp(r'^acc(Title|Descr)\b').hasMatch(line)) {
      if (line.startsWith('accDescr') && line.endsWith('{')) {
        while (i + 1 < lines.length && !lines[i].contains('}')) {
          i++;
        }
      }
      continue;
    }
    final keyword = RegExp(r'^(title|section)(?:\s+(.*))?$').firstMatch(line);
    if (keyword != null) {
      final value = mermaidPlainText(keyword[2] ?? '');
      if (value.isEmpty) throw bad();
      if (keyword[1] == 'title') {
        ownTitle = value;
      } else {
        sections.add(value);
      }
      continue;
    }
    final parts = [
      for (final p in line.split(_separator)) mermaidPlainText(p, br: '\n'),
    ];
    final events = parts.sublist(1);
    if (events.any((e) => e.isEmpty)) throw bad();
    if (parts.first.isEmpty) {
      // A line of more events for the period above, in the same section.
      if (events.isEmpty ||
          periods.isEmpty ||
          periods.last.section != sections.length - 1) {
        throw bad();
      }
      periods.last.events.addAll(events);
    } else {
      periods.add((
        text: parts.first,
        events: events,
        section: sections.length - 1,
      ));
    }
  }
  if (periods.isEmpty) {
    throw const MermaidParseError(1, 'timeline', 'empty');
  }

  const gap = 24.0;
  const pad = 16.0;
  const top = 40.0; // room for a section title
  const eventGap = 8.0;
  final periodSizes = [for (final p in periods) _size(p.text)];
  final eventSizes = [
    for (final p in periods) [for (final e in p.events) _size(e)],
  ];
  double widest(Iterable<(double, double)> sizes) =>
      sizes.fold(0, (n, s) => math.max(n, s.$1));
  double tallest(Iterable<(double, double)> sizes) =>
      sizes.fold(0, (n, s) => math.max(n, s.$2));
  double stack(List<(double, double)> sizes) =>
      sizes.fold(0, (n, s) => n + s.$2 + eventGap);

  final periodW = widest(periodSizes);
  final periodH = tallest(periodSizes);
  final eventW = widest(eventSizes.expand((s) => s));
  final cards = <BoardCard>[];
  final frames = <BoardFrame>[];
  final framed = sections.isNotEmpty;
  // The far side all frames share: their height (LR) or width (TD).
  var across = vertical
      ? pad + periodW + gap + eventW + pad
      : top + periodH + gap + eventSizes.map(stack).reduce(math.max) + pad;
  if (vertical) {
    for (final name in sections) {
      across = math.max(across, 8.0 * name.length + 32);
    }
  }

  void card(
    String cardId,
    String label,
    String color,
    int section,
    double x,
    double y,
    double w,
    double h,
  ) => cards.add(
    BoardCard(
      id: cardId,
      type: 'note',
      text: label,
      x: x,
      y: y,
      w: w,
      h: h,
      color: color,
      frame: section < 0 ? null : 'section$section',
    ),
  );

  var along = 0.0;
  var i = 0;
  while (i < periods.length) {
    final section = periods[i].section;
    final color = _colors[math.max(section, 0) % _colors.length];
    final start = along;
    if (framed) along += vertical ? top : pad;
    for (; i < periods.length && periods[i].section == section; i++) {
      final own = eventSizes[i];
      final columnW = math.max(periodSizes[i].$1, widest(own));
      final x = vertical ? pad : along;
      final y = vertical ? along : top;
      card(
        'p$i',
        periods[i].text,
        color,
        section,
        x,
        y,
        vertical ? periodW : columnW,
        vertical ? periodSizes[i].$2 : periodH,
      );
      var eventY = vertical ? y : y + periodH + gap;
      for (var e = 0; e < own.length; e++) {
        card(
          'p$i.$e',
          periods[i].events[e],
          color,
          section,
          vertical ? x + periodW + gap : x,
          eventY,
          vertical ? eventW : columnW,
          own[e].$2,
        );
        eventY += own[e].$2 + eventGap;
      }
      along += vertical
          ? math.max(periodSizes[i].$2, stack(own) - eventGap) + gap
          : columnW + gap;
    }
    along -= gap;
    if (framed) {
      along += pad;
      if (section >= 0) {
        final name = sections[section];
        if (!vertical) along = math.max(along, start + 8.0 * name.length + 32);
        frames.add(
          BoardFrame(
            id: 'section$section',
            title: name,
            x: vertical ? 0 : start,
            y: vertical ? start : 0,
            w: vertical ? across : along - start,
            h: vertical ? along - start : across,
            extra: {'color': color},
          ),
        );
      }
    }
    along += gap;
  }

  return Board(
    id: id,
    title: title == 'Mermaid' && ownTitle != null ? ownTitle : title,
    layout: 'free',
    cards: cards,
    frames: frames,
    edges: [
      for (var p = 1; p < periods.length; p++)
        BoardEdge(
          id: 'e$p',
          from: 'p${p - 1}',
          to: 'p$p',
          extra: const {'head': 'none', 'tail': 'none', 'style': 'solid'},
        ),
    ],
  );
}
