// Surface: barSearch
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

import 'find_actions.dart';

/// How many action rows stand before the pages.
const kActionRows = 3;

/// A small heading over a group of rows.
class GroupHeading extends StatelessWidget {
  const GroupHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kSpace8, kSpace12, kSpace8, kSpace4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

/// One [Find] as a row; [subtitle] says where or what it needs.
class FindTile extends StatelessWidget {
  const FindTile(
    this.find, {
    super.key,
    required this.onTap,
    this.title,
    this.subtitle,
  });
  final Find find;
  final String? title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AppTile(
    icon: find.icon,
    title: title ?? find.title,
    subtitle: subtitle,
    onTap: onTap,
  );
}

/// The "Do" and "Settings" groups of Search: [kActionRows] rows and a way to
/// the rest.
class ActionResults extends StatelessWidget {
  const ActionResults({
    super.key,
    required this.matches,
    required this.enabled,
    required this.expanded,
    required this.onMore,
    required this.onOpen,
  });

  final List<Find> matches;
  final Set<String> enabled;
  final bool expanded;
  final VoidCallback onMore;
  final ValueChanged<Find> onOpen;

  @override
  Widget build(BuildContext context) {
    final shown = expanded ? matches : matches.take(kActionRows).toList();
    final rest = matches.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (heading, setting) in const [
          ('Do', false),
          ('Settings', true),
        ])
          if (shown.any((f) => f.setting == setting)) ...[
            GroupHeading(heading),
            for (final find in shown)
              if (find.setting == setting)
                FindTile(
                  find,
                  subtitle: switch (find.needs(enabled)) {
                    final name? => 'Switch on $name to use it',
                    null => null,
                  },
                  onTap: () => onOpen(find),
                ),
          ],
        if (rest > 0)
          AppTile(
            key: const ValueKey('search-more-actions'),
            icon: Icons.expand_more,
            title: '$rest more to do or set',
            onTap: onMore,
          ),
      ],
    );
  }
}
