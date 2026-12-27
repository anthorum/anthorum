import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'constants.dart';

/// One choice of a [KindMenu]; [key] names its menu row for tests.
typedef KindChoice<T> = ({T value, String label, IconData icon, Key? key});

/// The name of what a page lists now, with a small down arrow ("Audio ▾").
/// Pressing it opens a menu with every kind, each with its icon, the current
/// one marked.
///
/// Use it where a page shows one of several lists (Library, its search)
/// instead of a tab bar. For a filter inside one list use a chip.
class KindMenu<T> extends StatelessWidget {
  const KindMenu({
    super.key,
    required this.kinds,
    required this.selected,
    required this.onSelected,
  });

  final List<KindChoice<T>> kinds;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = kinds.firstWhere((kind) => kind.value == selected);
    return MenuAnchor(
      menuChildren: [
        for (final kind in kinds)
          Semantics(
            identifier: 'kind-option-${kind.label}',
            selected: kind.value == selected,
            child: MenuItemButton(
              key: kind.key,
              leadingIcon: Icon(kind.icon, size: kIcon),
              trailingIcon: kind.value == selected
                  ? Icon(
                      AppIcons.accept,
                      size: kIconSmall,
                      color: theme.colorScheme.primary,
                    )
                  : null,
              style: MenuItemButton.styleFrom(
                minimumSize: const Size(0, kMinTapTarget),
                visualDensity: VisualDensity.standard,
              ),
              onPressed: () => onSelected(kind.value),
              child: Text(kind.label),
            ),
          ),
      ],
      builder: (context, menu, _) => Semantics(
        identifier: 'kind-menu',
        child: Tooltip(
          message: 'Choose what to show',
          child: TextButton(
            key: const Key('kind-menu'),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.onSurface,
              minimumSize: const Size(0, kMinTapTarget),
              visualDensity: VisualDensity.standard,
              padding: const EdgeInsets.symmetric(horizontal: kSpace8),
              textStyle: theme.textTheme.titleMedium,
            ),
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    current.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: kSpace4),
                const Icon(Icons.arrow_drop_down, size: kIcon),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The row under the app bar of a page with a [KindMenu]: the name of the
/// current kind, and at the end the icon buttons of its list. On a wide
/// window it ends with the list ([kListMaxWidth]), not with the window.
class KindRow extends StatelessWidget {
  const KindRow({super.key, required this.menu, this.actions = const []});

  final Widget menu;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kListMaxWidth),
      child: Padding(
        // The name's own padding brings its text to the 16 dp gutter.
        padding: const EdgeInsets.only(left: kSpace8),
        child: Row(
          children: [
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: menu),
            ),
            for (final action in actions)
              SizedBox.square(dimension: kMinTapTarget, child: action),
          ],
        ),
      ),
    ),
  );
}

/// The kinds of a page side by side, with the rest under "More": one row, so
/// that what a person looks for is on the screen. The chosen kind is always in
/// the row.
class KindBar<T> extends StatelessWidget {
  const KindBar({
    super.key,
    required this.kinds,
    required this.more,
    required this.selected,
    required this.onSelected,
  });

  /// In the row.
  final List<KindChoice<T>> kinds;

  /// In the menu of "More"; none hides it.
  final List<KindChoice<T>> more;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    ButtonStyle style(bool chosen) => TextButton.styleFrom(
      foregroundColor: chosen
          ? theme.colorScheme.onSecondaryContainer
          : theme.colorScheme.onSurfaceVariant,
      backgroundColor: chosen ? theme.colorScheme.secondaryContainer : null,
      minimumSize: const Size(0, kMinTapTarget),
      visualDensity: VisualDensity.standard,
      // Five kinds fit a 360 dp phone.
      padding: const EdgeInsets.symmetric(horizontal: kSpace8),
      textStyle: theme.textTheme.labelLarge,
    );
    return Row(
      children: [
        Flexible(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final kind in kinds)
                  Semantics(
                    identifier: 'kind-option-${kind.label}',
                    selected: kind.value == selected,
                    child: TextButton(
                      key: kind.key,
                      style: style(kind.value == selected),
                      onPressed: () => onSelected(kind.value),
                      child: Text(kind.label),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (more.isNotEmpty)
          MenuAnchor(
            menuChildren: [
              for (final kind in more)
                Semantics(
                  identifier: 'kind-option-${kind.label}',
                  child: MenuItemButton(
                    key: kind.key,
                    leadingIcon: Icon(kind.icon, size: kIcon),
                    style: MenuItemButton.styleFrom(
                      minimumSize: const Size(0, kMinTapTarget),
                      visualDensity: VisualDensity.standard,
                    ),
                    onPressed: () => onSelected(kind.value),
                    child: Text(kind.label),
                  ),
                ),
            ],
            builder: (context, menu, _) => Semantics(
              identifier: 'kind-menu',
              child: TextButton(
                key: const Key('kind-menu'),
                style: style(false),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('More'),
                    Icon(Icons.arrow_drop_down, size: kIcon),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
