import 'package:material_ui/material_ui.dart';

import '../constants.dart';

/// Fades the trailing edge of a horizontal scroller while more of it lies
/// past that edge, so a cut-off chip or tab reads as "scroll for more"
/// (persona night N-001, N-007: a row that scrolls but nothing says so).
///
/// Wrap the scroller itself (a horizontal [SingleChildScrollView], a
/// scrollable [TabBar]). The fade ignores taps and uses [color], the surface
/// colour by default.
class EdgeFade extends StatefulWidget {
  const EdgeFade({super.key, required this.child, this.color});

  final Widget child;
  final Color? color;

  @override
  State<EdgeFade> createState() => _EdgeFadeState();
}

class _EdgeFadeState extends State<EdgeFade> {
  bool _more = false;

  bool _update(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return false;
    final more = metrics.extentAfter > 0.5;
    if (more != _more && mounted) setState(() => _more = more);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.surface;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _update(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _update(n.metrics),
        child: Stack(
          children: [
            widget.child,
            if (_more)
              PositionedDirectional(
                key: const Key('edge-fade'),
                top: 0,
                bottom: 0,
                end: 0,
                width: kSpace24,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [color.withValues(alpha: 0), color],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
