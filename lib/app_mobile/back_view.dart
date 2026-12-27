import 'package:anthorum_core/anthorum_core.dart' show Board;
import 'package:anthorum_ui/surfaces.dart' show Surface;

import '../knowledge_screen.dart' show KnowledgeView;

/// A place that Back returns to.
typedef BackView = ({
  String mode,
  int destination,
  Surface libraryTab,
  KnowledgeView? knowledge,
  String? searchQuery,
  // Shown again over the view: the page was opened out of it.
  Board? board,
  // The page the board or the next page was opened over.
  String? note,
  // The table that was open there: another one may have taken its place.
  BackTable? table,
});

typedef BackTable = ({
  String kind,
  String? partOfId,
  ({String field, String id, String? title})? linksTo,
  String? viewId,
});
