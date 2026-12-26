import 'dart:async';

import 'package:anthorum_core/search_index.dart';
import 'package:material_ui/material_ui.dart';

import '../database/anthorum_database.dart';
import '../knowledge_screen.dart';
import '../models.dart';
import '../retrieval/hybrid_search.dart';
import '../vault_registry.dart';
import 'home_flow.dart';

/// What [SearchFlow] needs from the home screen besides [HomeHost].
abstract interface class SearchHost implements HomeHost {
  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry);

  int get destinationGeneration;

  set destinationGeneration(int value);

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  int get primaryDestination;

  set primaryDestination(int value);

  void rememberView({
    KnowledgeView? knowledge,
    String? searchQuery,
    bool today,
    String? page,
  });
}

/// Finds pages for a query and opens what a result points at.
class SearchFlow extends HomeFlow<SearchHost> {
  SearchFlow(super.home);

  Future<List<PkmsSearchResult>> searchNotes(
    VaultIndex fallbackIndex,
    String query, {
    String? tag,
    String? status,
  }) async {
    final recent = workspace.recentWrites.search(
      query,
      tag: tag,
      status: status,
    );
    final activeEntry = workspace.entry;
    Future<List<PkmsSearchResult>>? workerResults;
    if (activeEntry != null) {
      try {
        final db = await home.databaseForVault(activeEntry);
        if (db != null && await db.nodeProjectionComplete()) {
          // SQLite FTS and the worker's index answer side by side.
          workerResults = workspace.searchNotes(
            query,
            tag: tag,
            status: status,
          );
          final ids = await db.searchNodeIds(query);
          final byId = {for (final note in fallbackIndex.notes) note.id: note};
          final pathsById = await db.nodePathsForIds(ids);
          return [
            ...mergeKeywordResults(
              [
                for (var i = 0; i < ids.length; i++)
                  if ((byId[ids[i]] ??
                          fallbackIndex.notesByPath[pathsById[ids[i]]])
                      case final NoteRef note)
                    if ((tag == null || note.tags.contains(tag)) &&
                        (status == null || note.properties['status'] == status))
                      PkmsSearchResult(
                        id: note.id,
                        path: note.path,
                        title: note.title,
                        kind: note.kind,
                        tags: note.tags,
                        score: ids.length - i,
                      ),
              ],
              // A worker that failed costs its half, not what SQLite found.
              ids.isEmpty
                  ? await workerResults
                  : await workerResults.onError((_, _) => const []),
              recent: recent,
              query: query,
            ),
          ];
        }
      } catch (_) {
        // The derived index is optional; preserve the existing search path.
      }
    }
    return [
      ...mergeKeywordResults(
        const [],
        await (workerResults ??
            workspace.searchNotes(query, tag: tag, status: status)),
        recent: recent,
        query: query,
      ),
    ];
  }

  Future<String?> citationPath(ChunkCitation citation, VaultIndex ix) async {
    final entry = workspace.entry;
    final db = entry == null ? null : await home.databaseForVault(entry);
    final pathsById = db == null
        ? const <String, String>{}
        : await db.nodePathsForIds([citation.sourceId]);
    final locatorsById = db == null
        ? const <String, String>{}
        : await db.sourceLocatorsForIds([citation.sourceId]);
    return resolveCitationPath(
      sourceId: citation.sourceId,
      sourceLocator: citation.sourceLocator,
      sourceTitle: citation.sourceTitle,
      pathsById: pathsById,
      locatorsById: locatorsById,
      titlesByPath: {for (final note in ix.notes) note.path: note.title},
    );
  }

  Future<void> openSearchNote(
    String path,
    int previousDestination, {
    required String query,
    required int offset,
  }) async {
    final selection = ++home.destinationGeneration;
    Navigator.of(context).pop();
    rebuild(() => home.primaryDestination = previousDestination);
    await workspace.materializeEvent(path);
    if (!mounted || selection != home.destinationGeneration) return;
    if (await home.openNote(
          path,
          rememberView: false,
          searchQuery: query,
          searchOffset: offset,
        ) &&
        mounted) {
      home.rememberView(knowledge: KnowledgeView.search);
      rebuild(() {});
    }
  }
}
