import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';

import '../article_jobs.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../markdown_article_import.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../vault.dart';
import '../web_article.dart';
import '../web_clip_server.dart';
import 'home_flow.dart';

/// What [WebSaveFlow] needs from the home screen besides [HomeHost].
abstract interface class WebSaveHost implements HomeHost {
  Future<void> refreshArticleJobs();

  void showProcessingQueued();
}

/// Save from the web: the app itself turns a shared link, or the page a
/// browser button sends, into an article with its whole text.
class WebSaveFlow extends HomeFlow<WebSaveHost> {
  WebSaveFlow(super.home);

  /// Save from the web: the browser button's server, and when each queued
  /// page was last tried.
  Future<WebClipServer?>? webClipServer;

  final _pageTries = <String, ({DateTime at, int failed})>{};

  bool _savingPages = false;

  bool get _webOn => workspace.shows(Surface.webPages);

  /// Names this device in a new article job, so that this device saves the
  /// page and no other one does it too, the first one of a vault as well. Null,
  /// once a person switched it off, leaves the job to the article worker.
  String? get webSaver =>
      workspace.mayStart(Surface.webPages) ? vaultRegistry?.deviceId : null;

  /// Says what becomes of a page, in place of what was said before.
  void _sayPage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    showSnack(context, message);
  }

  void showPageQueued() => webSaver == null
      ? home.showProcessingQueued()
      : _sayPage('Saving the page…');

  /// The browser button's door, open on a computer while the extension is on.
  void updateWebClipServer() {
    final wanted =
        _webOn && vault != null && isDesktopPlatform && home.onDevice;
    if (wanted == (webClipServer != null)) return;
    if (!wanted) {
      final server = webClipServer;
      webClipServer = null;
      unawaited(server!.then((s) => s?.close()));
      return;
    }
    webClipServer = WebClipServer.start(_saveClippedPage)
        .then<WebClipServer?>((server) => server)
        .catchError((Object error) {
          // Another Anthorum window has it.
          debugPrint('Browser button: $error');
          return null;
        });
  }

  Future<WebClipResult> _saveClippedPage(WebPage page, String title) async {
    final v = vault;
    if (v == null) throw StateError('No vault is open');
    final saved = await _saveWebPage(v, page, address: page.url, title: title);
    _sayPage('${saved.isNew ? 'Saved' : 'Saved already'}: ${saved.title}');
    return (status: saved.isNew ? 'saved' : 'exists', title: saved.title);
  }

  /// Writes the article of [page], or finds the one that has this address.
  Future<({String path, String title, bool isNew})> _saveWebPage(
    Vault v,
    WebPage page, {
    required String address,
    String? title,
  }) async {
    final day = isoDay(DateTime.now());
    // Reading a long page takes a few hundred milliseconds.
    final markdown = await Isolate.run(
      () => webArticleMarkdown(page, address: address, day: day, title: title),
    );
    final draft = await buildMarkdownArticleDraft(
      bytes: utf8.encode(markdown),
      sourceName: Uri.parse(address).host,
    );
    if (!mounted || !identical(vault, v)) {
      throw StateError('The vault was closed');
    }
    // The page may have changed since; the note may have the reader's own
    // words in it, so it stays as it is.
    final existing = classifyMarkdownDuplicate(
      draft,
      (index?.notes ?? const <NoteRef>[]).where((n) => n.kind == 'article'),
    ).existing;
    if (existing != null) {
      return (path: existing.path, title: existing.title, isNew: false);
    }
    final assets = await downloadArticleImages(
      typst: draft.typstSource,
      articleId: draft.id,
      storage: v.storage,
    );
    if (!mounted || !identical(vault, v)) {
      throw StateError('The vault was closed');
    }
    final path = await nextMarkdownArticlePath(v.storage, draft.title);
    await v.saveNote(path, assets.typst);
    await workspace.persistCreatedNote(path);
    await workspace.refreshIndex(updateStatus: false, always: true);
    queueCloudSync();
    return (path: path, title: draft.title, isNew: true);
  }

  /// Saves the pages of the jobs this device took. No network: the job stays
  /// and is tried again later. No article in the page: the job is left to
  /// the article worker with the reason in it.
  Future<void> saveQueuedPages(Vault v, List<ArticleJob> jobs) async {
    workspace.linksWait = jobs.isNotEmpty;
    final device = webSaver;
    if (device == null || _savingPages) return;
    final now = DateTime.now();
    _savingPages = true;
    var finished = false;
    try {
      for (final job in jobs) {
        if (job.status != 'queued' || job.device != device) continue;
        final last = _pageTries[job.path];
        if (last != null && now.difference(last.at).inMinutes < 5) continue;
        _pageTries[job.path] = (at: now, failed: last?.failed ?? 0);
        try {
          final page = await fetchWebPage(job.url);
          final saved = await _saveWebPage(
            v,
            page,
            address: job.url,
            title: job.title,
          );
          await finishArticleJob(v.storage, job.path, notePath: saved.path);
          _sayPage(
            '${saved.isNew ? 'Saved' : 'Saved already'}: ${saved.title}',
          );
        } on WebPageUnreadable catch (error) {
          await releaseArticleJob(v.storage, job.path, reason: error.reason);
          _sayPage('Only the link was kept: ${error.reason}');
        } catch (error, stack) {
          final site = Uri.tryParse(job.url)?.host ?? '';
          unawaited(AppLog.instance?.record('web page $site', error, stack));
          // Without a connection it waits; a page that keeps failing goes to
          // the article worker instead of being tried for ever.
          final failed = (last?.failed ?? 0) + 1;
          if (error is! SocketException && error is! TimeoutException) {
            _pageTries[job.path] = (at: now, failed: failed);
            if (failed >= 3) {
              const reason = 'the page could not be read';
              await releaseArticleJob(v.storage, job.path, reason: reason);
              _sayPage('Only the link was kept: $reason');
              v.restoreWriteMarkers(job.path, stale: false, pendingSync: true);
              finished = true;
              continue;
            }
          }
          if (last == null) _sayPage('Not saved yet. Anthorum tries again.');
          continue;
        }
        v.restoreWriteMarkers(job.path, stale: false, pendingSync: true);
        finished = true;
      }
    } finally {
      _savingPages = false;
    }
    if (finished && mounted && identical(vault, v)) {
      workspace.queueCloudSync();
      unawaited(home.refreshArticleJobs());
    }
  }
}
