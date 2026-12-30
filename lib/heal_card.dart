import 'package:anthorum_core/anthorum_core.dart' show HealExample, HealRecord;

/// One review card: [before] and [after] are the span with context (`healPreview`).
class HealCard {
  const HealCard(
    this.record,
    this.before,
    this.after, {
    this.examples = const [],
  });
  final HealRecord record;
  final String before, after;

  /// The first places as whole lines, now and after the repair.
  final List<HealExample> examples;
}
