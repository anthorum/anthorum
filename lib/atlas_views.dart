import 'dart:convert';

import 'package:anthorum_core/graph.dart' show GraphEdgeKind;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteOrigin;

import 'atlas.dart';

const atlasViewsPath = '_system/graph/views.json';

/// One saved view. [extra] keeps keys this version does not know (and is
/// written back as it was read).
class AtlasView {
  const AtlasView({
    required this.name,
    required this.state,
    this.focusId,
    this.extra = const {},
  });
  final String name;
  final AtlasState state;

  /// The focused note's id (not its path), or null.
  final String? focusId;
  final Map<String, Object?> extra;
}

/// The saved views, in file order; `[]` when the file is missing, is not JSON,
/// has another `schema`, or holds no usable view.
Future<List<AtlasView>> readAtlasViews(VaultStorage storage) async {
  final file = await _readFile(storage);
  final views = file?['views'];
  if (file == null || views is! List) return const [];
  return [for (final item in views) ?_decode(item)];
}

/// Writes [views] as `_system/graph/views.json` (schema 1, two-space indent,
/// final newline), keeping unknown top-level keys of the file already there
/// and each view's [AtlasView.extra]. Two views with the same name (ignoring
/// case): the later replaces the earlier in place.
Future<void> writeAtlasViews(
  VaultStorage storage,
  List<AtlasView> views,
) async {
  final unique = <AtlasView>[];
  for (final view in views) {
    final at = unique.indexWhere(
      (v) => v.name.toLowerCase() == view.name.toLowerCase(),
    );
    if (at < 0) {
      unique.add(view);
    } else {
      unique[at] = view;
    }
  }
  final all = <String, Object?>{
    ...?await _readFile(storage),
    'schema': 1,
    'views': [for (final view in unique) _encode(view)],
  };
  await storage.createDirectory('_system/graph');
  await storage.writeText(
    atlasViewsPath,
    '${const JsonEncoder.withIndent('  ').convert(all)}\n',
  );
}

/// The file's top-level map when it is schema 1; null otherwise (missing,
/// corrupt, other schema). An IO error on an existing file propagates.
Future<Map<String, Object?>?> _readFile(VaultStorage storage) async {
  if (!await storage.exists(atlasViewsPath)) return null;
  try {
    final data = jsonDecode(await storage.readText(atlasViewsPath));
    if (data is Map && data['schema'] == 1) {
      return data.cast<String, Object?>();
    }
  } on FormatException {
    // A corrupt file reads as empty and is replaced on the next write.
  }
  return null;
}

const _known = {
  'name',
  'map',
  'lens',
  'hidden_origins',
  'hidden_kinds',
  'hidden_edges',
  'show_suggestions',
  'all_proposals',
  'unlinked_only',
  'window_days',
  'depth',
  'scope',
  'focus',
};

AtlasView? _decode(Object? item) {
  if (item is! Map) return null;
  final name = item['name'];
  if (name is! String || name.trim().isEmpty) return null;
  List<String> names(Object? v) => [
    if (v is List)
      for (final e in v)
        if (e is String) e,
  ];
  final map = item['map'];
  final focus = item['focus'];
  return AtlasView(
    name: name,
    focusId: focus is String ? focus : null,
    extra: {
      for (final e in item.entries)
        if (!_known.contains(e.key)) e.key as String: e.value,
    },
    state: AtlasState(
      map: map is String && atlasMaps.containsKey(map) ? map : 'local',
      lens: AtlasLens.values.asNameMap()[item['lens']] ?? AtlasLens.topic,
      hiddenOrigins: {
        for (final n in names(item['hidden_origins']))
          ?NoteOrigin.values.asNameMap()[n],
      },
      hiddenKinds: names(item['hidden_kinds']).toSet(),
      hiddenEdges: {
        for (final n in names(item['hidden_edges']))
          ?GraphEdgeKind.values.asNameMap()[n],
      },
      showSuggestions: item['show_suggestions'] != false,
      allProposals: item['all_proposals'] == true,
      unlinkedOnly: item['unlinked_only'] == true,
      windowDays: atlasWindows.contains(item['window_days'])
          ? item['window_days'] as int
          : 45,
      depth: atlasDepths.contains(item['depth']) ? item['depth'] as int : 2,
      scope: item['scope'] is String && _safeScope(item['scope'] as String)
          ? item['scope'] as String
          : '',
    ),
  );
}

Map<String, Object?> _encode(AtlasView view) {
  final state = view.state;
  return {
    ...view.extra,
    'name': view.name,
    'map': state.map,
    'lens': state.lens.name,
    'hidden_origins': [for (final o in state.hiddenOrigins) o.name]..sort(),
    'hidden_kinds': [...state.hiddenKinds]..sort(),
    'hidden_edges': [for (final e in state.hiddenEdges) e.name]..sort(),
    'show_suggestions': state.showSuggestions,
    'all_proposals': state.allProposals,
    'unlinked_only': state.unlinkedOnly,
    // Defaults are left out so older files and readers see no change.
    if (state.windowDays != 45) 'window_days': state.windowDays,
    if (state.depth != 2) 'depth': state.depth,
    if (state.scope.isNotEmpty) 'scope': state.scope,
    'focus': ?view.focusId,
  };
}

/// A saved scope is a relative folder prefix ending in `/`.
bool _safeScope(String scope) =>
    scope.endsWith('/') &&
    !scope.startsWith('/') &&
    !scope.split('/').contains('..');
