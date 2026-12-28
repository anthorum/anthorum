import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/ds.dart';

bool primaryNavIsWide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= 900 ||
    MediaQuery.sizeOf(context).height < 480;

/// The main places. The numbers are the ones the app has always used, so a
/// number kept from before still means the same place: 0 was Today, which is
/// the top of the Journal now, and 1 was the Journal as a place of its own.
const kJournalPlace = 0;
const kLibraryPlace = 2;
const kSearchPlace = 3;
const kMorePlace = 4;

const _places = [kJournalPlace, kLibraryPlace, kSearchPlace, kMorePlace];

/// The place an old or new destination number stands for; an unknown number
/// is the Journal, where the app opens.
int placeOf(int destination) =>
    _places.contains(destination) ? destination : kJournalPlace;

int _visibleIndex(int destination) => _places.indexOf(placeOf(destination));

int _destinationOf(int visible) => _places[visible];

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
      // Surface: barJournal
      NavigationDestination(icon: Icon(AppIcons.daily), label: 'Journal'),
      // Surface: barLibrary
      NavigationDestination(icon: Icon(AppIcons.library), label: 'Library'),
      // Surface: barSearch
      NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
      // Surface: barMore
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
      // Surface: barJournal
      NavigationRailDestination(
        icon: Icon(AppIcons.daily),
        label: Text('Journal'),
      ),
      // Surface: barLibrary
      NavigationRailDestination(
        icon: Icon(AppIcons.library),
        label: Text('Library'),
      ),
      // Surface: barSearch
      NavigationRailDestination(
        icon: Icon(Icons.search),
        label: Text('Search'),
      ),
      // Surface: barMore
      NavigationRailDestination(
        icon: Icon(AppIcons.overflow),
        label: Text('More'),
      ),
    ],
  );
}
