import 'package:material_ui/material_ui.dart';

import '../app_icons.dart';
import '../constants.dart';

/// A page's own title in an app bar. A long one takes a second line before it
/// is cut: on a phone one line holds only a few words.
class BarTitle extends StatelessWidget {
  const BarTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: DefaultTextStyle.of(context).style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout(maxWidth: box.maxWidth);
      final long = painter.didExceedMaxLines;
      painter.dispose();
      return Text(
        text,
        maxLines: long ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        // The same size, set closer so both lines fit the bar.
        style: long ? const TextStyle(height: 1.15) : null,
        textScaler: long
            ? MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.1)
            : null,
      );
    },
  );
}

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
