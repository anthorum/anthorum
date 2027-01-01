import 'package:material_ui/material_ui.dart';

import 'constants.dart';

/// The one row style for settings pages, the More drawer and other padded
/// containers: leading icon, title, optional subtitle and trailing widget.
///
/// Use it inside a container that already supplies the [kSpace16] page gutter
/// (an [AppSheet], a settings page). The tile adds [kSpace8] of its own so its
/// rounded highlight does not touch the text. For edge-to-edge lists (library
/// rows, search results) use a plain [ListTile], which takes the theme's
/// [kSpace16] inset and lines up with the same text column.
///
/// States: tappable when [onTap] is set, a plain info row when it is null,
/// dimmed and inert when [enabled] is false, tinted when [selected].
class AppTile extends StatelessWidget {
  const AppTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.selected = false,
    this.singleLineSubtitle = false,
    this.flat = false,
    this.count,
    this.chevron = false,
    this.meta,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// Null renders a read-only fact (App version, Local folder) with no ink.
  final VoidCallback? onTap;

  /// False dims the row and ignores taps, for actions that cannot run now.
  final bool enabled;

  /// Marks the current choice in a list of alternatives.
  final bool selected;

  /// Keeps long values such as paths on one ellipsised line.
  final bool singleLineSubtitle;

  final bool flat;
  final int? count;
  final bool chevron;
  final Widget? meta;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final subtitleText = subtitle == null
        ? null
        : Text(
            subtitle!,
            softWrap: !singleLineSubtitle,
            // Two lines of large text hold only a few words.
            maxLines: singleLineSubtitle
                ? 1
                : MediaQuery.textScalerOf(context).scale(10) > 12
                ? 5
                : 2,
            overflow: TextOverflow.ellipsis,
          );
    return ListTile(
      contentPadding: EdgeInsets.symmetric(
        horizontal: flat ? kSpace16 : kSpace8,
      ),
      shape: flat
          ? null
          : const RoundedRectangleBorder(borderRadius: kRadiusListTile),
      enabled: enabled,
      selected: selected,
      leading: Icon(icon, size: kIcon),
      title: Text(title),
      subtitle: meta == null
          ? subtitleText
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [?subtitleText, meta!],
            ),
      trailing:
          trailing ??
          (count == null && !chevron
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (count != null)
                      Text(
                        '$count',
                        style: text.labelLarge?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (count != null && chevron)
                      const SizedBox(width: kSpace8),
                    if (chevron) const Icon(Icons.chevron_right, size: kIcon),
                  ],
                )),
      onTap: onTap,
    );
  }
}
