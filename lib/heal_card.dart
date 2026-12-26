import 'package:anthorum_core/anthorum_core.dart' show HealRecord;

/// One review card: [before] and [after] are the span with context (`healPreview`).
class HealCard {
  const HealCard(this.record, this.before, this.after);
  final HealRecord record;
  final String before, after;
}
