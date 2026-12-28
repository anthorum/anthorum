// Surface: todayLinkedReferences
import 'dart:async';
import 'dart:typed_data';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'screenshot_strip.dart';
import 'package:flutter/foundation.dart'
    show SynchronousFuture, listEquals, setEquals;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_core/scanner.dart' show PagePart;

import '../controlled_editor.dart' show mentionParts;
import '../index_views.dart';
import '../rich_editor.dart' show passageChipLabel;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// "Pages that link here" (Logseq's linked references): every note that
/// mentions the current page, each with the excerpt line(s) where the mention occurs. Backlink paths come
/// from `VaultIndex.backlinksByTarget`; excerpts are extracted lazily from each
/// referencing note's source. Self-bounding (collapsible header + a height-
/// capped internal scroll) so it sits below an `Expanded` editor.
class LinkedReferences extends StatefulWidget {
  const LinkedReferences({
    super.key,
    this.title,
    this.day,
    this.imageResolver,
    required this.backlinks,
    required this.index,
    required this.targets,
    required this.readSource,
    required this.onOpenPath,
    this.parts = const [],
    this.citedIn = const [],
    this.citeKey,
    this.initiallyExpanded = false,
  });

  final String? title;
  final String? day;
  final Future<Uint8List?> Function(String)? imageResolver;
  final List<String> backlinks;
  final VaultIndex? index;

  /// The current page's identifiers (id / title / aliases), lowercased.
  final Set<String> targets;
  final Future<String> Function(String path) readSource;
  final ValueChanged<String> onOpenPath;

  /// The page's sections and passages; when there are any, references are
  /// grouped by the part their link points at.
  final List<PagePart> parts;

  /// Notes that cite this paper's [citeKey]; listed last, once each.
  final List<String> citedIn;
  final String? citeKey;

  /// The panel starts collapsed (header and count only) so the page's own
  /// content keeps the screen. A sheet the person opened to read the
  /// references passes true; its open/closed state stays local to it.
  final bool initiallyExpanded;

  @override
  State<LinkedReferences> createState() => _LinkedReferencesState();
}

class _LinkedReferencesState extends State<LinkedReferences> {
  final _sources = <String, Future<String>>{};

  /// What the index said about each of those pages when it was read, and the
  /// index then: the workspace changes its index in place.
  final _readAt = <String, Object?>{};
  Object? _index;

  Object? get _indexNow => (widget.index, widget.index?.viewsRevision);

  Object? _stampOf(String path) {
    final note = widget.index?.notesByPath[path];
    return note?.contentHash ?? note?.modifiedMillis;
  }

  @override
  void initState() {
    super.initState();
    _index = _indexNow;
  }

  /// Excerpts per (path, targets). The bytes were already cached, but the
  /// *parse* was not: every row re-ran `mentionParts`, which parses the
  /// whole referencing note, on every rebuild of this panel — so a hub note
  /// with 200 backlinks re-parsed 200 notes on every shell notify.
  final _excerpts = <String, Future<List<String>>>{};
  final _mentions = <String, Future<List<_Mention>>>{};
  Future<List<_PartGroup>>? _groups;
  // The panel is rebuilt when the window crosses the rail breakpoint, so the
  // choice lives outside the state (per panel title, for this app session).
  static final _expandedByTitle = <String?, bool>{};
  bool? _localExpanded;
  bool get _expanded => widget.initiallyExpanded
      ? _localExpanded ?? true
      : _expandedByTitle[widget.title] ?? false;
  void _toggle() => setState(() {
    if (widget.initiallyExpanded) {
      _localExpanded = !_expanded;
    } else {
      _expandedByTitle[widget.title] = !_expanded;
    }
  });

  Future<String> _source(String path) => _sources.putIfAbsent(path, () {
    _readAt[path] = _stampOf(path);
    final read = widget.readSource(path);
    // A page that could not be read is tried again, not kept as empty.
    unawaited(
      read.then<void>(
        (_) {},
        onError: (Object _) {
          if (!identical(_sources[path], read)) return;
          _sources.remove(path);
          bool of(String key, Object _) => key.split('\u0000').first == path;
          _excerpts.removeWhere(of);
          _mentions.removeWhere(of);
          _groups = null;
        },
      ),
    );
    return read;
  });

  Future<List<_Mention>> _mentionsFor(String path) => _mentions.putIfAbsent(
    '$path\u0000${widget.targets.join('\u0000')}',
    () async => mentionParts(await _source(path), widget.targets),
  );

  Future<List<String>> _excerptsFor(String path) => _excerpts.putIfAbsent(
    '$path\u0000${widget.targets.join('\u0000')}',
    () async => [for (final m in await _mentionsFor(path)) m.text],
  );

  /// Null for a page that could not be read: its link is listed without text.
  Future<T?> _orNone<T>(Future<T> read) async {
    try {
      return await read;
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('linked references', error, stack));
      return null;
    }
  }

  /// Whole page first, then the page's parts in order, then links to parts
  /// the page no longer has; empty groups are left out.
  Future<List<_PartGroup>> _groupByPart() async {
    final byKey = <String, List<(String, String)>>{};
    for (final path in widget.backlinks) {
      final mentions = await _orNone(_mentionsFor(path));
      if (mentions == null) byKey.putIfAbsent('u:', () => []).add((path, ''));
      for (final m in mentions ?? const <_Mention>[]) {
        final key = m.label != null ? 'l:${m.label}' : 'h:${m.heading ?? ''}';
        byKey.putIfAbsent(key, () => []).add((path, m.text));
      }
    }
    final groups = <_PartGroup>[];
    void take(String key, String title, IconData icon) {
      final rows = byKey.remove(key);
      if (rows != null) groups.add((title: title, icon: icon, rows: rows));
    }

    take('h:', 'Whole page', Icons.description_outlined);
    take('u:', 'Could not be read', AppIcons.warning);
    for (final part in widget.parts) {
      final passage = part.passage;
      if (passage == null) {
        take('h:${part.heading}', part.heading!, Icons.short_text);
      } else {
        take(
          'l:${passage.id}',
          passageChipLabel(passage.page, passage.quote),
          Icons.format_quote,
        );
      }
    }
    for (final key in byKey.keys.toList()) {
      take(key, key.substring(2), Icons.link_off);
    }
    final citeKey = widget.citeKey?.toLowerCase();
    if (citeKey != null && widget.citedIn.isNotEmpty) {
      groups.add((
        title: 'Cited in',
        icon: Icons.format_quote,
        rows: [
          for (final path in widget.citedIn.toSet())
            (
              path,
              mentionParts(await _orNone(_source(path)) ?? '', {
                    citeKey,
                  }).firstOrNull?.text ??
                  '',
            ),
        ],
      ));
    }
    return groups;
  }

  // shortcut: grouping reads every backlink's source, so a hub page with more
  // than 100 links keeps the lazy flat list; index link parts if that bites.
  bool get _grouped =>
      (widget.parts.isNotEmpty || widget.citedIn.isNotEmpty) &&
      widget.backlinks.length <= 100;

  @override
  void didUpdateWidget(LinkedReferences old) {
    super.didUpdateWidget(old);
    if (_index != _indexNow) {
      _index = _indexNow;
      final changed = {
        for (final path in _sources.keys)
          if (_readAt[path] != _stampOf(path)) path,
      };
      if (changed.isNotEmpty) {
        bool stale(String key, Object _) =>
            changed.contains(key.split('\u0000').first);
        _sources.removeWhere(stale);
        _excerpts.removeWhere(stale);
        _mentions.removeWhere(stale);
        _groups = null;
      }
    }
    // By content, not identity: the parent builds `targets: {…}` as a fresh
    // set literal on every build, so `!=` would be true every time and the
    // cache would clear on every rebuild — exactly the cost it exists to
    // avoid.
    if (!setEquals(old.targets, widget.targets)) {
      _excerpts.clear();
      _mentions.clear();
      _groups = null;
    }
    if (!identical(old.parts, widget.parts) ||
        !listEquals(old.backlinks, widget.backlinks) ||
        !listEquals(old.citedIn, widget.citedIn)) {
      _groups = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.day != null)
            ScreenshotStrip(
              index: widget.index,
              day: widget.day!,
              onOpenPath: widget.onOpenPath,
              imageResolver: widget.imageResolver,
            ),
          const Divider(height: 1),
          InkWell(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace16,
                vertical: kSpace12,
              ),
              child: Row(
                children: [
                  const Icon(AppIcons.backlinks, size: kIconDense),
                  const SizedBox(width: kSpace8),
                  Expanded(
                    child: Text(
                      '${widget.title ?? 'Pages that link here'} (${widget.backlinks.length})',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Icon(_expanded ? Icons.expand_more : Icons.chevron_right),
                ],
              ),
            ),
          ),
          if (_expanded)
            // Flexible: inside a height-capped parent the list shrinks and
            // scrolls instead of overflowing.
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.35,
                ),
                child: _grouped
                    ? _buildGroups(context)
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: kSpace8),
                        itemCount: widget.backlinks.length,
                        itemBuilder: (context, i) {
                          final path = widget.backlinks.elementAt(i);
                          return _Reference(
                            title:
                                widget.index?.notesByPath[path]?.title ?? path,
                            kind:
                                widget.index?.notesByPath[path]?.kind ?? 'note',
                            subtitle: _referenceSubtitle(
                              widget.index?.notesByPath[path],
                            ),
                            excerpts: _excerptsFor(path),
                            onOpen: () => widget.onOpenPath(path),
                          );
                        },
                      ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGroups(BuildContext context) => FutureBuilder<List<_PartGroup>>(
    future: _groups ??= _groupByPart(),
    builder: (context, snapshot) {
      final groups = snapshot.data ?? const <_PartGroup>[];
      // Only whole-page links: the plain list, without a lone header.
      final headers =
          groups.length > 1 || groups.firstOrNull?.title != 'Whole page';
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: kSpace8),
        children: [
          for (final group in groups) ...[
            if (headers)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  kSpace16,
                  kSpace8,
                  kSpace16,
                  0,
                ),
                child: Row(
                  children: [
                    Icon(group.icon, size: kIconInline),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${group.title} (${group.rows.length})',
                        key: const Key('linked-part'),
                        style: Theme.of(context).textTheme.labelLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            for (final (path, text) in group.rows)
              _Reference(
                title: widget.index?.notesByPath[path]?.title ?? path,
                kind: widget.index?.notesByPath[path]?.kind ?? 'note',
                subtitle: _referenceSubtitle(widget.index?.notesByPath[path]),
                excerpts: SynchronousFuture([if (text.isNotEmpty) text]),
                onOpen: () => widget.onOpenPath(path),
              ),
          ],
        ],
      );
    },
  );
}

typedef _Mention = ({String text, String? heading, String? label});
typedef _PartGroup = ({
  String title,
  IconData icon,
  List<(String, String)> rows,
});

String? _referenceSubtitle(NoteRef? note) =>
    note?.date != null && note!.date != note.title
    ? '${note.kind} · ${note.date}'
    : null;

class _Reference extends StatelessWidget {
  const _Reference({
    required this.title,
    required this.kind,
    this.subtitle,
    required this.excerpts,
    required this.onOpen,
  });

  final String title;
  final String kind;
  final String? subtitle;

  /// Already parsed and cached by the parent — see `_excerptsFor`.
  final Future<List<String>> excerpts;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: kSpace16,
          vertical: kSpace8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  iconForKind(kind),
                  size: kIconInline,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(left: 22),
                child: Text(
                  subtitle!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                ),
              ),
            FutureBuilder<List<String>>(
              future: excerpts,
              builder: (context, snapshot) {
                final excerpts = snapshot.data ?? const <String>[];
                if (excerpts.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 2, left: 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final line in excerpts)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            line,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
