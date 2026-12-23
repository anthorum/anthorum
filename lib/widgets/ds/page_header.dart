import 'package:material_ui/material_ui.dart';

import '../app_icons.dart';
import '../constants.dart';

/// A shared top bar for main pages.
class PageHeader extends StatelessWidget implements PreferredSizeWidget {
  const PageHeader({
    super.key,
    this.title,
    this.titleWidget,
    this.count,
    this.icon,
    this.leading,
    this.onSearch,
    this.searchActive = false,
    this.onMore,
    this.actions = const [],
    this.compact = false,
    this.titleSpacing,
  });

  final String? title;
  final Widget? titleWidget;
  final int? count;
  final IconData? icon;
  final Widget? leading;
  final VoidCallback? onSearch;
  final bool searchActive;
  final VoidCallback? onMore;
  final List<Widget> actions;
  final bool compact;

  /// The gap on both sides of the title; null is the app bar's own.
  final double? titleSpacing;

  double get _height => compact ? kMinTapTarget : kToolbarHeight;

  @override
  Size get preferredSize => Size.fromHeight(_height);

  @override
  Widget build(BuildContext context) {
    assert(
      (title == null) != (titleWidget == null),
      'set exactly one of title and titleWidget',
    );
    return AppBar(
      toolbarHeight: _height,
      automaticallyImplyLeading: false,
      leading: leading,
      centerTitle: false,
      titleSpacing: titleSpacing,
      title:
          titleWidget ??
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: kIcon),
                const SizedBox(width: kSpace8),
              ],
              Flexible(
                child: Text(
                  count == null ? title! : '$title · $count',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
      actions: [
        ...actions,
        if (onSearch != null)
          IconButton(
            key: const ValueKey('page-header-search'),
            tooltip: 'Search',
            icon: Icon(searchActive ? AppIcons.close : Icons.search),
            onPressed: onSearch,
          ),
        if (onMore != null)
          IconButton(
            key: const ValueKey('page-header-more'),
            tooltip: 'More',
            icon: const Icon(AppIcons.overflow),
            onPressed: onMore,
          ),
      ],
    );
  }
}
