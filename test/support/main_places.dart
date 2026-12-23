import 'package:anthorum/widgets/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A main place in the bar (phone) or the rail (large window), by its label:
/// Journal, Library, Search or More.
Finder mainPlace(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is NavigationBar || widget is NavigationRail,
  ),
  matching: find.byIcon(switch (label) {
    'Journal' => AppIcons.daily,
    'Library' => AppIcons.library,
    'Search' => Icons.search,
    'More' => AppIcons.overflow,
    _ => throw ArgumentError.value(label, 'label', 'not a main place'),
  }),
);

/// The visible position of a destination number (0, 2, 3 or 4).
int barIndex(int destination) => [0, 2, 3, 4].indexOf(destination);
