import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/enrich.dart';
import 'package:material_ui/material_ui.dart';

import '../article_jobs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_core/models.dart';
import '../rich_editor.dart';
import '../vault.dart';
import 'home_flow.dart';

/// Pages that are never articles: sign-ins, searches, access errors, images.
/// Same rule as `_NOT_ARTICLES` in tool/enrich_worker.py.
final _notArticles = RegExp(
  r'//(?:login|accounts|auth)\.|google\.[a-z.]+/search|/_layouts/|AccessDenied'
  r'|\.(?:png|jpe?g|gif|webp|svg|zip)(?:[?#]|$)',
  caseSensitive: false,
);

/// What [ArticleLinksFlow] needs from the home screen besides [HomeHost].
abstract interface class ArticleLinksHost implements HomeHost {
  bool get enrichAutoWrite;

  Future<void> refreshArticleJobs();

  AnthorumEditingController get richController;

  void showProcessingQueued();

  String? get webSaver;
}

/// Links typed in the journal become articles (through the existing article
/// pipeline), and each bare link then becomes a link to its article.
class ArticleLinksFlow extends HomeFlow<ArticleLinksHost> {
  ArticleLinksFlow(super.home);

  DateTime? _articleRelinkAt;

  Future<void> relinkFinishedArticles(
    Vault v,
    List<ArticleJob> before,
    List<ArticleJob> after,
  ) async {
    final origins = <String>{};
    for (final path in vanishedJobPaths(before, after)) {
      try {
        final origin = doneJobOrigin(await v.storage.readText(path));
        if (origin != null) origins.add(origin);
      } catch (_) {
        continue;
      }
    }
    // shortcut: reads every job file per refresh (~120 today); index jobs by origin if the folder grows past a few thousand.
    try {
      origins.add(await v.todayNote());
    } catch (_) {
      // Today's note may be unavailable; relink the vanished job origins.
    }
    for (final origin in origins) {
      try {
        await relinkArticles(v, only: origin);
      } catch (error) {
        debugPrint('Could not relink finished articles: $error');
      }
    }
  }

  /// Magic > Save links as articles: the bare links in the selection (in the
  /// whole note when nothing is selected) are queued for the article worker;
  /// links whose article is already done are replaced at once.
  Future<void> saveLinksAsArticles() async {
    final v = vault;
    final path = note;
    if (v == null || path == null) return;
    if (dirty && !await save(syncAfter: false)) return;
    final selected = home.richController.selectedPlainText;
    final urls = {
      for (final link in bareLinks(workspace.source))
        if (selected.isEmpty || selected.contains(link.url)) link.url,
    };
    final relinked = await relinkArticles(v, only: path, asked: true);
    var queued = 0;
    for (final url in urls) {
      if (_notArticles.hasMatch(url)) continue;
      final job = SharedArticle(url, origin: path);
      if (await job.enqueue(v.storage, device: home.webSaver) != null) continue;
      v.restoreWriteMarkers(job.path, stale: false, pendingSync: true);
      queued++;
    }
    if (!context.mounted) return;
    if (queued > 0) {
      workspace.queueCloudSync();
      unawaited(home.refreshArticleJobs());
      home.showProcessingQueued();
      return;
    }
    showSnack(
      context,
      relinked == 0
          ? 'No new links to save'
          : relinked == 1
          ? 'Linked 1 article that was ready'
          : 'Linked $relinked articles that were ready',
    );
  }

  /// Replaces the bare link of every finished article job in the note it came
  /// from. On its own (desktop) only past days: today may be open on another
  /// device. [only] is one note, today included; when a person [asked] for it, a
  /// link whose article was asked for from another note counts too.
  // ponytail: reads every job file; index jobs by origin if the folder grows
  // past a few thousand.
  Future<int> relinkArticles(
    Vault v, {
    String? only,
    bool asked = false,
  }) async {
    final currentIndex = index;
    const directory = '_system/jobs/articles';
    if (currentIndex == null || !await v.storage.exists(directory)) return 0;
    final today = await v.todayNote();
    final byOrigin = <String, List<(String, NoteRef)>>{};
    for (final entry in await v.storage.list(path: directory)) {
      if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
      try {
        if (jsonDecode(await v.storage.readText(entry.path))
            case final Map<String, dynamic> job &&
                {
                  'status': 'done',
                  'url': final String url,
                  'note_path': final String notePath,
                }) {
          final origin = asked ? only : job['origin'];
          if (only != null && origin != only) continue;
          // An article's own page keeps the address it came from.
          if (origin is! String || origin == notePath) continue;
          if (only == null && origin == today) continue;
          if (currentIndex.notesByPath[notePath] case final article?) {
            byOrigin.putIfAbsent(origin, () => []).add((url, article));
          }
        }
      } catch (_) {
        // A worker may be rewriting the file; next pass.
      }
    }
    var changed = 0;
    for (final MapEntry(key: origin, value: done) in byOrigin.entries) {
      final String source;
      try {
        source = origin == note
            ? workspace.source
            : await v.storage.readText(origin);
      } catch (_) {
        continue;
      }
      var linked = source;
      for (final (url, article) in done) {
        linked = linkArticle(linked, url, article);
      }
      if (linked == source) continue;
      if (await workspace.mutateNote(
        origin,
        (current) => current == source ? linked : current,
      )) {
        changed++;
      }
    }
    return changed;
  }

  /// Desktop: at most every 5 minutes, whenever the workspace changes.
  void queueArticleRelink() {
    final v = vault;
    if (v == null || !home.enrichAutoWrite) return;
    final now = DateTime.now();
    if (_articleRelinkAt case final last?
        when now.difference(last) < const Duration(minutes: 5)) {
      return;
    }
    _articleRelinkAt = now;
    unawaited(relinkArticles(v).catchError((_) => 0));
  }
}
