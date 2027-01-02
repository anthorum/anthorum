import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:anthorum_core/storage.dart';

final _webAddress = RegExp(r'https?://[^\s<>]+');

/// [url] without the signs of the sentence around it: "(see https://x.pt/a)."
/// A bracket that belongs to the address stays.
String _withoutSentenceEnd(String url) {
  while (true) {
    final end = url[url.length - 1];
    final open = const {')': '(', ']': '[', '}': '{'}[end];
    if (open != null
        ? open.allMatches(url).length >= end.allMatches(url).length
        : !'.,;:!?\'"»”’'.contains(end)) {
      return url;
    }
    url = url.substring(0, url.length - 1);
  }
}

/// A shared web URL, preserving its exact spelling for the worker's job id.
class SharedArticle {
  const SharedArticle(this.url, {this.title, this.origin});

  final String url;
  final String? title;

  /// The note the link was written in: when the article is done, that note's
  /// bare link becomes a link to the article.
  final String? origin;

  static SharedArticle? parse(String text, {String? title}) {
    for (final match in _webAddress.allMatches(text)) {
      final url = _withoutSentenceEnd(match.group(0)!);
      final uri = Uri.tryParse(url);
      if (uri == null || uri.host.isEmpty) continue;
      final label = title?.trim();
      return SharedArticle(
        url,
        title: label == null || label.isEmpty ? null : label,
      );
    }
    return null;
  }

  String get path =>
      '_system/jobs/articles/${sha1.convert(utf8.encode(url))}.json';

  /// Re-sharing must not reset a claimed or completed job. [device] is the
  /// device whose app saves the page itself (Save from the web); without it
  /// the job waits for the article worker. Null when the page is asked for now,
  /// for a job that failed as well; else what its job says already.
  Future<String?> enqueue(
    VaultStorage storage, {
    DateTime? now,
    String? device,
  }) async {
    String? from;
    if (await storage.exists(path)) {
      final job = ArticleJob._read(await storage.readText(path));
      final status = job?['status'];
      // Just now half written by a worker or a sync: there is a job. One that
      // stays broken shows nowhere, so the page is asked for again.
      final written = (await storage.stat(path))?.modified;
      final broken =
          status is! String &&
          written != null &&
          (now ?? DateTime.now()).difference(written) >
              const Duration(minutes: 1);
      if (!broken && status != 'failed' && status != 'error') {
        return status is String ? status : 'queued';
      }
      from = job?['origin'] as String?;
    }
    await storage.createDirectory('_system/jobs/articles');
    await storage.writeText(
      path,
      jsonEncode({
        'url': url,
        if (title != null) 'title': title,
        'origin': ?from ?? origin,
        'device': ?device,
        'shared_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
        'status': 'queued',
      }),
    );
    return null;
  }

  /// What to say when [enqueue] found a job with [status].
  static String askedBefore(String status) => status == 'done'
      ? 'This link is saved already'
      : 'This link waits in Incoming already';
}

class ArticleJob {
  const ArticleJob({
    required this.path,
    required this.url,
    required this.status,
    this.title,
    this.device,
  });

  final String path;
  final String url;
  final String status;
  final String? title;

  /// The device whose app saves the page itself.
  final String? device;

  static Map<String, dynamic>? _read(String text) {
    try {
      final job = jsonDecode(text);
      return job is Map<String, dynamic> ? job : null;
    } on FormatException {
      return null;
    }
  }
}

Future<void> _editJob(
  VaultStorage storage,
  String path,
  void Function(Map<String, dynamic> job) edit,
) async {
  final job = jsonDecode(await storage.readText(path)) as Map<String, dynamic>;
  edit(job);
  await storage.writeText(path, jsonEncode(job));
}

/// Marks a job done, with the note that has the article, as the article
/// worker does.
Future<void> finishArticleJob(
  VaultStorage storage,
  String path, {
  required String notePath,
}) => _editJob(storage, path, (job) {
  job
    ..remove('device')
    ..['status'] = 'done'
    ..['note_path'] = notePath;
});

/// Gives a job this device could not do back to the queue of the article
/// worker, with the [reason].
Future<void> releaseArticleJob(
  VaultStorage storage,
  String path, {
  required String reason,
}) => _editJob(storage, path, (job) {
  job
    ..remove('device')
    ..['app_error'] = reason;
});

Set<String> vanishedJobPaths(List<ArticleJob> before, List<ArticleJob> after) {
  final remaining = after.map((job) => job.path).toSet();
  return before.map((job) => job.path).toSet().difference(remaining);
}

String? doneJobOrigin(String jobJsonText) {
  try {
    final data = jsonDecode(jobJsonText);
    if (data is Map && data['status'] == 'done') {
      final origin = data['origin'];
      if (origin is String && origin.isNotEmpty) return origin;
    }
  } catch (_) {
    return null;
  }
  return null;
}

Future<List<ArticleJob>> loadArticleJobs(VaultStorage storage) async {
  const directory = '_system/jobs/articles';
  if (!await storage.exists(directory)) return const [];
  final jobs = <ArticleJob>[];
  for (final entry in await storage.list(path: directory)) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    try {
      final data = jsonDecode(await storage.readText(entry.path));
      if (data is! Map<String, dynamic>) continue;
      final status = data['status'];
      final url = data['url'];
      if ((status != 'queued' && status != 'processing') ||
          url is! String ||
          _webAddress.matchAsPrefix(url)?.end != url.length ||
          (Uri.tryParse(url)?.host ?? '').isEmpty) {
        continue;
      }
      jobs.add(
        ArticleJob(
          path: entry.path,
          url: url,
          status: status as String,
          title: data['title'] is String ? data['title'] as String : null,
          device: data['device'] is String ? data['device'] as String : null,
        ),
      );
    } on FormatException {
      // A worker can be partway through replacing a status file. Retry on refresh.
    }
  }
  jobs.sort((a, b) => a.path.compareTo(b.path));
  return jobs;
}
