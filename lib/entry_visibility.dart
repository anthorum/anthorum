/// Entries that are empty on a first day show only when they have something
/// (NU.10). Search still finds them before that.
library;

import 'package:anthorum_core/models.dart';

/// Graph: once some page links to another.
bool showsGraph(VaultIndex? index) =>
    index != null &&
    index.backlinksByTarget.entries.any(
      (entry) =>
          index.notesByPath.containsKey(entry.key) &&
          entry.value.any((from) => from != entry.key),
    );

/// Today, as the entries see it; a test sets a day of its own.
DateTime Function() entryDay = DateTime.now;

/// Your year: in December and January.
bool showsYearRecap(DateTime now) =>
    now.month == DateTime.december || now.month == DateTime.january;

/// Linked pages of the page at [path]: once it links somewhere, something links
/// to it, it names a file, or its day has [dayItems].
bool showsLinkedPages(VaultIndex? index, String? path, {int dayItems = 0}) {
  if (dayItems > 0) return true;
  if (index == null || path == null) return false;
  final note = index.notesByPath[path];
  return (index.backlinksByTarget[path]?.isNotEmpty ?? false) ||
      (note?.outgoingLinks.isNotEmpty ?? false) ||
      (note?.fileRefs.isNotEmpty ?? false);
}

/// Older versions: once the page has one.
bool showsOlderVersions(int versions) => versions > 0;
