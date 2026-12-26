import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'constants.dart';

/// The color treatment used by a property pill.
enum PropertyPillTone { neutral, primary, tertiary }

/// Whether a link [target] is an external OpenLabTwin entity (`olt-…`), which
/// is drawn with the lab icon.
bool isOltTarget(String target) => target.startsWith('olt-');

/// A compact label for select, status, or relation values.
class PropertyPill extends StatelessWidget {
  /// Creates a property pill with [label] and an optional tap callback.
  const PropertyPill(
    this.label, {
    super.key,
    this.tone = PropertyPillTone.neutral,
    this.onTap,
    this.showClose = false,
    this.leading,
  });

  /// The text shown inside the pill.
  final String label;

  /// The color treatment applied to the pill.
  final PropertyPillTone tone;

  /// Called when the pill is tapped.
  final VoidCallback? onTap;

  /// Reserves room at the end and draws a close glyph; the tap itself is
  /// handled by the link field's removable pill.
  final bool showClose;

  /// Drawn before the label at kIconSmall, in the label colour.
  final IconData? leading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (background, foreground) = switch (tone) {
      PropertyPillTone.neutral => (
        scheme.surfaceContainerHighest,
        scheme.onSurface,
      ),
      PropertyPillTone.primary => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      PropertyPillTone.tertiary => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
    };
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelMedium?.copyWith(color: foreground),
    );
    final pill = DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(kRadiusSmall),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: kSpace8,
          right: showClose ? kSpace4 : kSpace8,
          top: kSpace4,
          bottom: kSpace4,
        ),
        child: showClose || leading != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null) ...[
                    Icon(leading, size: kIconSmall, color: foreground),
                    const SizedBox(width: kSpace4),
                  ],
                  Flexible(child: text),
                  if (showClose) ...[
                    const SizedBox(width: kSpace4),
                    Icon(AppIcons.close, size: kIconSmall, color: foreground),
                  ],
                ],
              )
            : text,
      ),
    );
    if (onTap == null) return pill;
    return Semantics(
      button: true,
      child: ConstrainedBox(
        key: const Key('property-pill-hit'),
        constraints: const BoxConstraints(
          minWidth: kMinTapTarget,
          minHeight: kMinTapTarget,
        ),
        child: InkWell(
          onTap: onTap,
          child: Align(heightFactor: 1, widthFactor: 1, child: pill),
        ),
      ),
    );
  }
}
