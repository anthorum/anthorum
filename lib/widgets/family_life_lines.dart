import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'constants.dart';
import 'ds/app_empty_state.dart';
import 'family_marks.dart';

/// Life lines of a family tree: one bar per person on a year axis, split where
/// the name changed, with the dated marriages, divorces, births and adoptions
/// drawn between the rows. A guessed start or end of a bar fades out.
class FamilyLifeLinesView extends StatefulWidget {
  const FamilyLifeLinesView({
    super.key,
    required this.data,
    required this.onTap,
    this.faded = const {},
    this.today,
  });

  final FamilyTreeData data;

  /// People a filter fades, shown as in the tree.
  final Set<String> faded;

  /// A person's name or bar was tapped, at this place on the screen.
  final void Function(String id, Offset at) onTap;

  /// Fixes "today" in tests.
  final DateTime? today;

  @override
  State<FamilyLifeLinesView> createState() => _FamilyLifeLinesViewState();
}

/// Zoom as a multiple of the width that fits all years.
const _zooms = [1, 2, 4, 8];

/// The closest two year labels of the ruler may come.
const _labelGap = 56.0;

/// As high as a bar of the Gantt view.
const _barHeight = 32.0;

String _zoomLabel(int zoom) => zoom == 1 ? 'Fit' : '$zoom×';

class _FamilyLifeLinesViewState extends State<FamilyLifeLinesView> {
  int _zoom = 1;
  Offset _at = Offset.zero;
  final _head = ScrollController();
  final _body = ScrollController();

  @override
  void initState() {
    super.initState();
    _body.addListener(_follow);
  }

  void _follow() {
    if (_head.hasClients && _head.offset != _body.offset)
      _head.jumpTo(_body.offset);
  }

  @override
  void dispose() {
    _head.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final today = (widget.today ?? DateTime.now()).year;
    final lines = familyLifeLines(widget.data, today: today);
    if (lines.rows.isEmpty) {
      return const AppEmptyState(
        icon: Icons.view_timeline_outlined,
        title: 'No people',
        hint: 'The family tree is empty.',
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final first = lines.rows.map((r) => r.start).reduce(math.min) ~/ 10 * 10;
    final last =
        (math.max(today, lines.rows.map((r) => r.end).reduce(math.max)) ~/ 10 +
            1) *
        10;
    // Surnames take the container colours in the order they appear.
    final colours = [
      (scheme.primaryContainer, scheme.onPrimaryContainer),
      (scheme.secondaryContainer, scheme.onSecondaryContainer),
      (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      (scheme.surfaceContainerHighest, scheme.onSurface),
    ];
    final surnames = <String, int>{};
    for (final row in lines.rows) {
      for (final s in row.segments) {
        surnames.putIfAbsent(s.surname, () => surnames.length % colours.length);
      }
    }

    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final nameWidth = constraints.maxWidth >= 720 ? 240.0 : 128.0;
          final yearWidth =
              math.max(1.0, constraints.maxWidth - nameWidth) /
              (last - first) *
              _zoom;
          final width = (last - first) * yearWidth;
          final step = const [
            10,
            20,
            50,
          ].firstWhere((s) => s * yearWidth >= _labelGap, orElse: () => 100);
          final ticks = [
            for (var y = (first / step).ceil() * step; y < last; y += step) y,
          ];
          double x(int year) => (year - first) * yearWidth;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: MenuAnchor(
                  builder: (context, menu, _) => TextButton.icon(
                    key: const ValueKey('life-zoom'),
                    onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.arrow_drop_down),
                    label: Text(_zoomLabel(_zoom)),
                  ),
                  menuChildren: [
                    for (final z in _zooms)
                      MenuItemButton(
                        onPressed: () => setState(() => _zoom = z),
                        child: Text(_zoomLabel(z)),
                      ),
                  ],
                ),
              ),
              Row(
                children: [
                  SizedBox(width: nameWidth),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _head,
                      scrollDirection: Axis.horizontal,
                      physics: const NeverScrollableScrollPhysics(),
                      child: SizedBox(
                        width: width,
                        height: MediaQuery.textScalerOf(
                          context,
                        ).scale(_barHeight),
                        child: Stack(
                          children: [
                            for (final y in ticks)
                              Positioned(
                                left: x(y) + kSpace4,
                                top: 0,
                                bottom: 0,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '$y',
                                    style: text.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: nameWidth,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [for (final row in lines.rows) _name(row)],
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          controller: _body,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: width,
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: _YearLines([
                                      for (final y in ticks)
                                        (x(y), y % 50 == 0),
                                    ], scheme.outlineVariant),
                                  ),
                                ),
                                // The lines pass behind the bars, so no name
                                // is crossed; dots and signs go on top.
                                Positioned.fill(
                                  child: CustomPaint(
                                    key: const ValueKey('life-links'),
                                    painter: _Links(
                                      lines,
                                      widget.faded,
                                      x,
                                      scheme,
                                      marks: false,
                                    ),
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (final row in lines.rows)
                                      _lane(
                                        row,
                                        x,
                                        width,
                                        (s) => colours[surnames[s]!],
                                      ),
                                  ],
                                ),
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: CustomPaint(
                                      key: const ValueKey('life-marks'),
                                      painter: _Links(
                                        lines,
                                        widget.faded,
                                        x,
                                        scheme,
                                        marks: true,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: x(today) - 1,
                                  top: 0,
                                  bottom: 0,
                                  child: IgnorePointer(
                                    child: Container(
                                      key: const ValueKey('life-today'),
                                      width: 2,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// [child] faded as a card of the tree is.
  Widget _fade(String id, Widget child) =>
      Opacity(opacity: widget.faded.contains(id) ? 0.3 : 1, child: child);

  Widget _name(FamilyLifeRow row) => _fade(
    row.id,
    InkWell(
      key: ValueKey('life-name-${row.id}'),
      onTapDown: (d) => _at = d.globalPosition,
      onTap: () => widget.onTap(row.id, _at),
      child: SizedBox(
        height: kMinTapTarget,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: kSpace16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              widget.data.titles[row.id] ?? row.id,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ),
      ),
    ),
  );

  Widget _lane(
    FamilyLifeRow row,
    double Function(int) x,
    double width,
    (Color, Color) Function(String surname) colourOf,
  ) {
    final style = Theme.of(context).textTheme.labelMedium;
    final left = x(row.start);
    // A life of less than a year still shows.
    final barWidth = math.max(kSpace8, x(row.end) - left);
    Widget bar = ClipRRect(
      borderRadius: BorderRadius.circular(kRadiusSmall),
      child: SizedBox(
        width: barWidth,
        height: _barHeight,
        child: Stack(
          children: [
            for (final (i, s) in row.segments.indexed)
              Positioned(
                left: x(s.from) - left,
                // A hair of background marks where the name changed.
                width: i == row.segments.length - 1
                    ? barWidth - (x(s.from) - left)
                    : math.max(0.0, x(s.to) - x(s.from) - 1),
                top: 0,
                bottom: 0,
                child: ColoredBox(
                  key: ValueKey('life-segment-${row.id}-$i'),
                  color: colourOf(s.surname).$1,
                  child: x(s.to) - x(s.from) < kMinTapTarget
                      ? null
                      : Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: kSpace8,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style?.copyWith(
                                color: colourOf(s.surname).$2,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
    if (row.startGuess || row.endGuess) {
      final edge = math.min(0.4, _barHeight / barWidth);
      final solid = Theme.of(context).colorScheme.shadow.withValues(alpha: 1);
      final clear = solid.withValues(alpha: 0);
      bar = ShaderMask(
        key: ValueKey('life-guess-${row.id}'),
        blendMode: BlendMode.dstIn,
        // Only the alpha of these counts.
        shaderCallback: (bounds) => LinearGradient(
          colors: [
            row.startGuess ? clear : solid,
            solid,
            solid,
            row.endGuess ? clear : solid,
          ],
          stops: [0, edge, 1 - edge, 1],
        ).createShader(bounds),
        child: bar,
      );
    }
    final names = [for (final s in row.segments) s.name].join(', then ');
    return SizedBox(
      width: width,
      height: kMinTapTarget,
      child: Stack(
        children: [
          Positioned(
            left: left,
            top: kSpace8,
            child: _fade(
              row.id,
              Semantics(
                button: true,
                excludeSemantics: true,
                onTap: () => widget.onTap(row.id, _at),
                label:
                    '$names, ${row.startGuess ? 'about ' : ''}${row.start} to '
                    '${row.endGuess ? 'about ' : ''}${row.end}',
                child: InkWell(
                  key: ValueKey('life-bar-${row.id}'),
                  onTapDown: (d) => _at = d.globalPosition,
                  onTap: () => widget.onTap(row.id, _at),
                  child: bar,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A dotted line at every tick of the ruler, stronger every 50 years.
class _YearLines extends CustomPainter {
  const _YearLines(this.ticks, this.color);
  final List<(double, bool)> ticks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (x, strong) in ticks) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = strong ? 2 : 1;
      _dashed(canvas, x, 0, size.height, paint, 2, 4);
    }
  }

  @override
  bool shouldRepaint(_YearLines old) => true;
}

/// A vertical line at [x], in dashes of [dash] with [gap] between them.
void _dashed(
  Canvas canvas,
  double x,
  double from,
  double to,
  Paint paint,
  double dash,
  double gap,
) {
  for (var y = from; y < to; y += dash + gap) {
    canvas.drawLine(Offset(x, y), Offset(x, math.min(to, y + dash)), paint);
  }
}

/// A vertical line at the link's year: solid for a marriage or birth, dashed
/// for a divorce or adoption; couples carry their sign.
class _Links extends CustomPainter {
  const _Links(
    this.lines,
    this.faded,
    this.x,
    this.scheme, {
    required this.marks,
  });
  final FamilyLifeLines lines;
  final Set<String> faded;
  final double Function(int) x;
  final ColorScheme scheme;

  /// Paints the dots and signs, else the lines.
  final bool marks;

  @override
  void paint(Canvas canvas, Size size) {
    final rows = {
      for (final (i, row) in lines.rows.indexed)
        row.id: (i + 0.5) * kMinTapTarget,
    };
    for (final link in lines.links) {
      final from = rows[link.from]!, to = rows[link.to]!;
      final couple =
          link.kind == FamilyLifeLinkKind.marriage ||
          link.kind == FamilyLifeLinkKind.divorce;
      final color = switch (link.kind) {
        FamilyLifeLinkKind.marriage ||
        FamilyLifeLinkKind.divorce => scheme.onSurfaceVariant,
        FamilyLifeLinkKind.birth => scheme.outline,
        FamilyLifeLinkKind.adoption => scheme.tertiary,
      };
      final dim = faded.contains(link.from) || faded.contains(link.to);
      final paint = Paint()
        ..color = color.withValues(alpha: dim ? 0.3 : 1)
        ..strokeWidth = 1.5;
      final at = x(link.year);
      final dashed =
          link.kind == FamilyLifeLinkKind.divorce ||
          link.kind == FamilyLifeLinkKind.adoption;
      if (!marks) {
        _dashed(
          canvas,
          at,
          math.min(from, to),
          math.max(from, to),
          paint,
          4,
          dashed ? 4 : 0,
        );
        continue;
      }
      if (couple) {
        // The couple's sign stands between two rows, not on a bar.
        final gap = ((from + to) / 2 / kMinTapTarget).round() * kMinTapTarget;
        final sign = link.kind == FamilyLifeLinkKind.marriage
            ? 'married'
            : 'divorced';
        final spot = Offset(at, gap);
        canvas.drawRect(
          Rect.fromCenter(
            center: spot,
            width: familySignSize(sign).width + 4,
            height: familySignSize(sign).height,
          ),
          Paint()..color = scheme.surface,
        );
        paintFamilySign(canvas, spot, sign, paint.color);
      }
      if (link.kind == FamilyLifeLinkKind.birth) {
        canvas.drawCircle(Offset(at, to), 3, paint);
      } else if (link.kind == FamilyLifeLinkKind.adoption) {
        // On the bar's edge: its name may run past the year.
        canvas.drawCircle(
          Offset(at, to + (from < to ? -1 : 1) * _barHeight / 2),
          3,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Links old) => true;
}
