/// A page that already exists with a namespace title like "A/B/C".
class NamespacePage {
  final String id;
  final String title;
  final List<String> aliases;

  const NamespacePage(this.id, this.title, this.aliases);
}

/// A single change to apply to make a page or ancestor namespaced.
class NamespaceChange {
  /// Page being changed, or null when the page must be created.
  final String? existingId;

  /// Full path, e.g. "A/B/C".
  final String fullPath;

  /// New title, e.g. "C".
  final String newTitle;

  /// Parent path, e.g. "A/B", or null for a root segment.
  final String? parentPath;

  const NamespaceChange({
    this.existingId,
    required this.fullPath,
    required this.newTitle,
    this.parentPath,
  });
}

/// The result of planning namespaces: changes to apply and titles to skip.
class NamespacePlan {
  final List<NamespaceChange> changes;
  final List<String> skipped;

  const NamespacePlan(this.changes, this.skipped);
}

/// Plans namespace changes for a set of pages.
NamespacePlan planNamespaces(List<NamespacePage> pages) {
  final List<NamespaceChange> changes = <NamespaceChange>[];
  final List<String> skipped = <String>[];
  final Set<String> claimed = <String>{};

  // Pass 1: each namespaced page's own change.
  for (final NamespacePage page in pages) {
    final String title = _namespaceTitle(page.title);
    if (!title.contains('/')) {
      continue;
    }

    final List<String> segments = title
        .split('/')
        .map((s) => s.trim())
        .toList();

    if (_isSkipped(segments, logseqFile: page.title.contains('___'))) {
      if (!skipped.contains(page.title)) {
        skipped.add(page.title);
      }
      continue;
    }

    final String fullPath = segments.join('/');
    final String key = fullPath.toLowerCase();
    if (claimed.contains(key)) {
      continue;
    }
    claimed.add(key);

    final String newTitle = segments.last;
    final String? parentPath = segments.length > 1
        ? segments.sublist(0, segments.length - 1).join('/')
        : null;

    changes.add(
      NamespaceChange(
        existingId: page.id,
        fullPath: fullPath,
        newTitle: newTitle,
        parentPath: parentPath,
      ),
    );
  }

  // Pass 2: ensure each ancestor path has exactly one change.
  for (final NamespacePage page in pages) {
    final String title = _namespaceTitle(page.title);
    if (!title.contains('/')) {
      continue;
    }

    final List<String> segments = title
        .split('/')
        .map((s) => s.trim())
        .toList();
    if (_isSkipped(segments, logseqFile: page.title.contains('___'))) {
      continue;
    }

    for (int depth = segments.length - 1; depth >= 1; depth--) {
      final List<String> ancestorSegments = segments.sublist(0, depth);
      final String ancestorPath = ancestorSegments.join('/');
      final String key = ancestorPath.toLowerCase();

      if (claimed.contains(key)) {
        continue;
      }

      final String ancestorNewTitle = ancestorSegments.last;
      final String? ancestorParentPath = ancestorSegments.length > 1
          ? ancestorSegments.sublist(0, ancestorSegments.length - 1).join('/')
          : null;

      final String? existingId = _findExistingAncestorId(
        ancestorPath,
        ancestorNewTitle,
        pages.where((p) => !changes.any((c) => c.existingId == p.id)).toList(),
      );

      claimed.add(key);
      // A page already planned under another path but aliased to this one
      // (Portugal, alias Португалия) is reused unchanged: same title and no
      // parent, which applyNamespacePlan treats as a mapping, not a write.
      final NamespacePage? aliased = existingId != null
          ? null
          : _uniqueAliasPage(key, pages);
      changes.add(
        aliased != null
            ? NamespaceChange(
                existingId: aliased.id,
                fullPath: ancestorPath,
                newTitle: aliased.title,
                parentPath: null,
              )
            : NamespaceChange(
                existingId: existingId,
                fullPath: ancestorPath,
                newTitle: ancestorNewTitle,
                parentPath: ancestorParentPath,
              ),
      );
    }
  }

  changes.sort(_compareByDepthThenAlpha);
  return NamespacePlan(changes, skipped);
}

/// [logseqFile]: the title is a Logseq `a___b` file name, so the namespace is
/// certain and the prose rules (a dot, a long phrase, length) do not apply (1201).
bool _isSkipped(List<String> segments, {bool logseqFile = false}) {
  for (final String segment in segments) {
    if (segment.isEmpty) {
      return true;
    }
    if (segment.length > 80 && !logseqFile) {
      return true;
    }
  }
  final String joined = segments.join('/');
  if (joined.contains('://')) {
    return true;
  }
  if (!logseqFile &&
      segments.any(
        (segment) =>
            segment.startsWith('www.') ||
            segment.split(RegExp(r'\s+')).length > 4 ||
            RegExp(r'[.!?].+').hasMatch(segment),
      )) {
    return true;
  }
  if (joined.startsWith('r/') || joined.startsWith('u/')) {
    return true;
  }
  // A phrase ending in a unit (`avg speed km/h`) is not a namespace; a bare
  // `UX/UI` still is, as in Logseq.
  for (var i = 0; i + 1 < segments.length; i++) {
    final words = segments[i].split(RegExp(r'\s+'));
    if (words.length > 1 &&
        words.last.length <= 3 &&
        segments[i + 1].length <= 3) {
      return true;
    }
  }
  final RegExp academicYear = RegExp(r'^\d{4}/\d{4}');
  if (academicYear.hasMatch(joined)) {
    return true;
  }
  return false;
}

String? _findExistingAncestorId(
  String ancestorPath,
  String ancestorNewTitle,
  List<NamespacePage> pages,
) {
  final String key = ancestorPath.toLowerCase();

  // A page whose title equals the ancestor path.
  for (final NamespacePage page in pages) {
    if (_namespaceTitle(page.title).toLowerCase() == key) {
      return page.id;
    }
  }

  // A page whose alias equals the ancestor path.
  for (final NamespacePage page in pages) {
    for (final String alias in page.aliases) {
      if (alias.trim().toLowerCase() == key) {
        return page.id;
      }
    }
  }

  // A page whose title equals the last segment and whose alias equals path.
  for (final NamespacePage page in pages) {
    if (_namespaceTitle(page.title).toLowerCase() !=
        ancestorNewTitle.toLowerCase()) {
      continue;
    }
    for (final String alias in page.aliases) {
      if (alias.trim().toLowerCase() == key) {
        return page.id;
      }
    }
  }

  return null;
}

int _compareByDepthThenAlpha(NamespaceChange a, NamespaceChange b) {
  final int depthA = a.fullPath.split('/').length;
  final int depthB = b.fullPath.split('/').length;
  if (depthA != depthB) {
    return depthA.compareTo(depthB);
  }
  return a.fullPath.toLowerCase().compareTo(b.fullPath.toLowerCase());
}

/// Logseq file names spell `a/b` as `a___b`; both mean the same namespace.
String _namespaceTitle(String title) => title.trim().replaceAll('___', '/');

/// The one page whose alias equals [key] (lower-cased), claimed or not; a
/// page inside that namespace can never be its own ancestor.
NamespacePage? _uniqueAliasPage(String key, List<NamespacePage> pages) {
  final matches = pages
      .where(
        (p) =>
            !_namespaceTitle(p.title).toLowerCase().startsWith('$key/') &&
            p.aliases.any((a) => a.trim().toLowerCase() == key),
      )
      .toList();
  return matches.length == 1 ? matches.single : null;
}
