import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../ds/app_icons.dart';
import '../ds/constants.dart';
import '../ds/app_sheet.dart';
import 'quick_filters.dart';

/// One thing to do with an item or a list: the same entry in a card's menu,
/// on a long press and on a table row.
class ListAction {
  const ListAction(
    this.label,
    this.icon,
    this.onSelected, {
    this.selected = false,
    this.destructive = false,
    this.subtitle,
  });

  final String label;

  /// One line on what it does, under the name in a menu.
  final String? subtitle;
  final IconData icon;
  final VoidCallback onSelected;

  /// Marks the value the item has now.
  final bool selected;
  final bool destructive;
}

/// What makes a [DatabaseScreen] a list inside another page, such as a tab of
/// Library: no title of its own, one row of chips and controls, and items
/// that open where they belong instead of as records.
class ListShell {
  const ListShell({
    required this.home,
    required this.openRow,
    this.cardOf,
    this.gallery = false,
    this.actionsOf,
    this.top = const [],
    this.search,
    this.tree,
    this.controlsOf,
    this.chips = const [],
    this.narrowed = false,
    this.onAll,
    required this.empty,
  });

  /// The list's own chips, after the one of [home].
  final List<Widget> chips;

  /// One of [chips] narrows the list: the chip of [home] is not the chosen one
  /// and a tap on it calls [onAll].
  final bool narrowed;
  final VoidCallback? onAll;

  /// Draws the shown rows as a tree: a fourth layout of the list. The view
  /// keeps the choice in its extra field [treeKey].
  final Widget Function(BuildContext context, List<int> rows)? tree;
  static const treeKey = 'tree';

  /// Controls that belong to the chosen chip, before the layout button.
  final List<Widget> Function(QuickFilter? chip)? controlsOf;

  /// The view behind "All": how the list looks when nothing is chosen.
  final DatabaseView home;

  final void Function(int row) openRow;

  /// The card of a row; null draws the record card of every table.
  final Widget Function(BuildContext context, int row)? cardOf;

  /// Cards are square pictures side by side.
  final bool gallery;

  final List<ListAction> Function(int row)? actionsOf;

  /// What scrolls above the first card, such as "Continue reading".
  final List<Widget> top;

  /// The search field, while search is open.
  final Widget? search;

  /// Shown when no item is left.
  final Widget Function(BuildContext context) empty;
}

/// Put around the lists of a page that shows one kind at a time (Library): the
/// list draws [menu] at the start of its first row, with its own buttons at the
/// end of that row, and its chips in the row under it.
class ListHeading extends InheritedWidget {
  const ListHeading({super.key, required this.menu, required super.child});

  final Widget menu;

  static Widget? menuOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ListHeading>()?.menu;

  @override
  bool updateShouldNotify(ListHeading old) => menu != old.menu;
}

/// The rows of a menu of actions, for every menu made of [ListAction]s.
List<PopupMenuEntry<ListAction>> listActionItems(
  BuildContext context,
  List<ListAction> actions,
) {
  final error = Theme.of(context).colorScheme.error;
  return [
    for (final action in actions)
      PopupMenuItem(
        value: action,
        child: Row(
          children: [
            Icon(
              action.selected ? Icons.check : action.icon,
              size: kIcon,
              color: action.destructive ? error : null,
            ),
            const SizedBox(width: kSpace12),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    action.label,
                    style: action.destructive ? TextStyle(color: error) : null,
                  ),
                  if (action.subtitle case final subtitle?)
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
  ];
}

/// The menu button of a card.
class ListActionsButton extends StatelessWidget {
  const ListActionsButton({
    super.key,
    required this.actions,
    this.tooltip = 'More',
    this.icon = const Icon(AppIcons.overflow, size: kIcon),
    this.style,
    this.title,
  });

  final List<ListAction> Function() actions;
  final String tooltip;

  /// The heading of the sheet a phone shows; the tooltip when not given.
  final String? title;
  final Widget icon;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) {
    // A phone opens them from below, where one thumb reaches (NU.14).
    if (MediaQuery.sizeOf(context).width < kSheetMaxWidth) {
      return IconButton(
        tooltip: tooltip,
        icon: icon,
        style: style,
        onPressed: () => showListActions(
          context,
          title: title ?? tooltip,
          actions: actions(),
        ),
      );
    }
    return PopupMenuButton<ListAction>(
      tooltip: tooltip,
      icon: icon,
      style: style,
      onSelected: (action) => action.onSelected(),
      itemBuilder: (context) => listActionItems(context, actions()),
    );
  }
}

/// The same actions as a sheet, for a long press.
Future<void> showListActions(
  BuildContext context, {
  required String title,
  required List<ListAction> actions,
}) async {
  if (actions.isEmpty) return;
  final chosen = await showAppSheet<ListAction>(
    context,
    isScrollControlled: true,
    builder: (_) => ListActionsSheet(title: title, actions: actions),
  );
  chosen?.onSelected();
}

// Frame: list_actions_sheet
/// Returns the chosen action.
class ListActionsSheet extends StatelessWidget {
  const ListActionsSheet({
    super.key,
    required this.title,
    required this.actions,
  });

  final String title;
  final List<ListAction> actions;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return AppSheet(
      title: title,
      children: [
        for (final action in actions)
          ListTile(
            leading: Icon(action.icon),
            title: Text(action.label),
            subtitle: action.subtitle == null ? null : Text(action.subtitle!),
            selected: action.selected,
            trailing: action.selected ? const Icon(Icons.check) : null,
            textColor: action.destructive ? error : null,
            iconColor: action.destructive ? error : null,
            onTap: () => Navigator.pop(context, action),
          ),
      ],
    );
  }
}

/// The card of a list that is not made of pictures: a small picture or icon,
/// the name, one line of facts, then what can be changed in place.
class ContentCard extends StatelessWidget {
  const ContentCard({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle = '',
    this.details,
    this.actions,
    required this.onOpen,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Widget? details;
  final List<ListAction> Function()? actions;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: leading,
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: subtitle.isEmpty && details == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (subtitle.isNotEmpty)
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              ?details,
            ],
          ),
    trailing: actions == null
        ? null
        : ListActionsButton(title: title, actions: actions!),
    onTap: onOpen,
    onLongPress: actions == null
        ? null
        : () => showListActions(context, title: title, actions: actions!()),
  );
}
