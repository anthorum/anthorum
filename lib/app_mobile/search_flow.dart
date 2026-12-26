import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../database/anthorum_database.dart';
import '../knowledge_screen.dart';
import 'package:anthorum_core/models.dart';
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

/// Opens what a search result points at.
class SearchFlow extends HomeFlow<SearchHost> {
  SearchFlow(super.home);

  Future<String?> citationPath(ChunkCitation citation, VaultIndex ix) async {
    final entry = workspace.entry;
    final db = entry == null ? null : await home.databaseForVault(entry);
    final locatorsById = db == null
        ? const <String, String>{}
        : await db.sourceLocatorsForIds([citation.sourceId]);
    return resolveCitationPath(
      sourceId: citation.sourceId,
      sourceLocator: citation.sourceLocator,
      sourceTitle: citation.sourceTitle,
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
