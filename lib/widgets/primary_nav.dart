import 'package:material_ui/material_ui.dart';

import 'ds/ds.dart';

bool primaryNavIsWide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= 900 ||
    MediaQuery.sizeOf(context).height < 480;

/// Destinations stay numbered 0 Today, 1 Journal, 2 Library, 3 Search,
/// 4 More for the shell. Search is part of Library now (opened from the
/// search icon in the top bar), so the bar shows four items: destination 3
/// highlights Library, and the fourth item reports 4 (More).
int _visibleIndex(int destination) => switch (destination) {
  3 => 2,
  4 => 3,
  _ => destination,
};

int _destinationOf(int visible) => visible == 3 ? 4 : visible;

/// Shared main navigation, opened from the shell and from Search.
class PrimaryNavigationBar extends StatelessWidget {
  const PrimaryNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => NavigationBar(
    selectedIndex: _visibleIndex(selectedIndex),
    onDestinationSelected: (i) => onSelected(_destinationOf(i)),
    destinations: const [
      NavigationDestination(icon: Icon(AppIcons.today), label: 'Today'),
      NavigationDestination(icon: Icon(AppIcons.daily), label: 'Journal'),
      NavigationDestination(icon: Icon(AppIcons.library), label: 'Library'),
      NavigationDestination(icon: Icon(AppIcons.overflow), label: 'More'),
    ],
  );
}

/// Shared main navigation, opened from the shell and from Search.
class PrimaryNavigationRail extends StatelessWidget {
  const PrimaryNavigationRail({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.compactHeight,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool compactHeight;

  @override
  Widget build(BuildContext context) => NavigationRail(
    selectedIndex: _visibleIndex(selectedIndex),
    onDestinationSelected: (i) => onSelected(_destinationOf(i)),
    scrollable: compactHeight,
    labelType: compactHeight
        ? NavigationRailLabelType.none
        : NavigationRailLabelType.all,
    destinations: const [
      NavigationRailDestination(
        icon: Icon(AppIcons.today),
        label: Text('Today'),
      ),
      NavigationRailDestination(
        icon: Icon(AppIcons.daily),
        label: Text('Journal'),
      ),
      NavigationRailDestination(
        icon: Icon(AppIcons.library),
        label: Text('Library'),
      ),
      NavigationRailDestination(
        icon: Icon(AppIcons.overflow),
        label: Text('More'),
      ),
    ],
  );
}
