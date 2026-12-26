import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show ClassReadiness;

import 'package:anthorum_ui/ds/constants.dart';

/// Review-queue card: one entity class has enough decisions for a small model.
/// An answer is only written down; training one is a step outside the app.
/// [onAnswer] gets `accepted`, `seen` (not now) or `rejected`.
class SlmCard extends StatelessWidget {
  const SlmCard({super.key, required this.readiness, required this.onAnswer});

  final ClassReadiness readiness;
  final ValueChanged<String> onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final plural = pluralLabelForKind(readiness.kind);
    final size = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        const Size(kMinTapTarget, kMinTapTarget),
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      elevation: kElevation0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusMedium),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(kSpace12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$plural are ready for a small model',
              style: theme.textTheme.titleMedium?.copyWith(
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: kSpace8),
            Text(
              'Based on ${readiness.accepts + readiness.rejects} decisions '
              'about ${readiness.entities} ${plural.toLowerCase()}; '
              '${readiness.rejects} were rejections.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: kSpace8),
            Text(
              'Nothing switches now. Your answer is noted, and the general '
              'model keeps working until a small one is trained and matches it.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: kSpace8),
            Wrap(
              spacing: kSpace8,
              children: [
                FilledButton(
                  key: const ValueKey('slm-accept'),
                  style: size,
                  onPressed: () => onAnswer('accepted'),
                  child: const Text('Mark as ready'),
                ),
                TextButton(
                  key: const ValueKey('slm-later'),
                  style: size,
                  onPressed: () => onAnswer('seen'),
                  child: const Text('Not now'),
                ),
                TextButton(
                  key: const ValueKey('slm-no'),
                  style: size,
                  onPressed: () => onAnswer('rejected'),
                  child: const Text('No'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
