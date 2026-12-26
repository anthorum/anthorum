import 'package:material_ui/material_ui.dart';

import 'constants.dart';

/// A titled group of rows in a settings page or sheet: a divider, a small
/// `labelMedium` header announced as a heading, then [children] (usually
/// [AppTile]s).
///
/// Pass `divider: false` for the first section so the page does not open with
/// a rule.
class AppSection extends StatelessWidget {
  const AppSection({
    super.key,
    required this.title,
    required this.children,
    this.divider = true,
    this.flat = false,
  });

  final String title;
  final List<Widget> children;
  final bool divider;
  final bool flat;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: flat
        ? [
            AppSectionHeader(title: title),
            for (final child in children) ...[const Divider(height: 1), child],
            const Divider(height: 1),
          ]
        : [
            if (divider) const Divider(height: kSpace16),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace8,
                vertical: kSpace4,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            ...children,
          ],
  );
}

/// A section heading that can be used independently in a lazy list.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.trailing,
    this.onTap,
  });

  final String title;
  final int? count;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace16,
        vertical: kSpace4,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              count == null ? title : '$title · $count',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
    return Semantics(
      header: true,
      child: onTap == null
          ? label
          : InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kMinTapTarget),
                child: Align(alignment: Alignment.centerLeft, child: label),
              ),
            ),
    );
  }
}
