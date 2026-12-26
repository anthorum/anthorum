import 'package:flutter/widgets.dart';

/// A widget in the text that does not make the text new when only the widget
/// is: the editor builds its chips and formulas again at every redraw, and a
/// text that is not equal to the one before is laid out from the start (0.6 s
/// for 300 pages).
///
/// The new widget still comes on screen, because the text field hands its
/// widgets over apart from the text, and one that changes its size asks for a
/// new layout by itself.
class SteadyWidgetSpan extends WidgetSpan {
  const SteadyWidgetSpan({
    required super.child,
    super.alignment,
    super.baseline,
    super.style,
  });

  @override
  bool operator ==(Object other) =>
      other is SteadyWidgetSpan &&
      other.alignment == alignment &&
      other.baseline == baseline &&
      other.style == style;

  @override
  int get hashCode => Object.hash(alignment, baseline, style);
}
