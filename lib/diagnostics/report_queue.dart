// Feature: vaults
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:anthorum_core/storage.dart' show writeFileAtomic;
import 'package:anthorum_ui/http_limits.dart';

/// A folder of our Nextcloud that takes files from anyone who has its link and
/// shows nothing back ("File request" in Nextcloud, with 29 or newer).
class ReportFolder {
  const ReportFolder._(this._uri);

  /// Null when [link] is empty or not such a link: `https://<host>/s/<token>`.
  static ReportFolder? parse(String link) {
    final uri = Uri.tryParse(link.trim());
    if (uri == null || !uri.isScheme('https') && uri.host != '127.0.0.1') {
      return null;
    }
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parts.length < 2 || parts[parts.length - 2] != 's') return null;
    final token = parts.removeLast();
    parts.removeLast();
    if (parts.lastOrNull == 'index.php') parts.removeLast();
    return ReportFolder._(
      uri.replace(
        pathSegments: [...parts, 'public.php', 'dav', 'files', token],
      ),
    );
  }

  final Uri _uri;

  Uri file(String name) =>
      _uri.replace(pathSegments: [..._uri.pathSegments, name]);
}

/// Reports that wait for the network, one file each, the oldest first.
class ReportQueue {
  ReportQueue(this.folder, this.target, {HttpClient Function()? client})
    : _client = client ?? limitedClient;

  /// More than this would be the same trouble again and again.
  static const mostWaiting = 50;
  static const keptFor = Duration(days: 30);
  static const _pause = Duration(minutes: 10);

  final Directory folder;
  final ReportFolder target;
  final HttpClient Function() _client;
  Future<int>? _sending;
  DateTime? _notBefore;

  /// [name] begins with the time, so that the oldest comes first.
  Future<void> add(String name, Map<String, Object?> report) async {
    await folder.create(recursive: true);
    final waiting = await _waiting();
    for (final old in waiting.take(max(0, waiting.length - mostWaiting + 1))) {
      await old.delete();
    }
    await writeFileAtomic(
      File('${folder.path}/$name'),
      utf8.encode(const JsonEncoder.withIndent(' ').convert(report)),
    );
  }

  Future<List<File>> _waiting() async {
    if (!await folder.exists()) return [];
    return [
      await for (final entry in folder.list())
        if (entry is File && entry.path.endsWith('.json')) entry,
    ]..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<void> clear() async {
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  /// Sends what waits and answers how many arrived. Stops at the first that
  /// did not: no network, or a server that asks for a pause.
  Future<int> send({required bool Function() allowed}) =>
      _sending ??= _send(allowed).whenComplete(() => _sending = null);

  Future<int> _send(bool Function() allowed) async {
    if (_notBefore case final wait? when DateTime.now().isBefore(wait)) {
      return 0;
    }
    final waiting = await _waiting();
    if (waiting.isEmpty) return 0;
    final http = _client();
    var sent = 0;
    var refused = false;
    try {
      for (final file in waiting) {
        if (!allowed()) break;
        if (DateTime.now().difference(await file.lastModified()) > keptFor) {
          await file.delete();
          continue;
        }
        final uri = target.file(file.uri.pathSegments.last);
        final response = await sendWithin(
          http,
          'PUT',
          uri,
          headers: const {
            'content-type': 'application/json',
            'user-agent': 'anthorum',
            // Nextcloud wants it when it does not share with other servers.
            'x-requested-with': 'XMLHttpRequest',
          },
          body: await file.readAsString(),
        );
        await textOf(response, uri);
        final status = response.statusCode;
        if (status == 409 || status == 500) {
          // Perhaps this file alone: it waits, and the next may pass.
          refused = true;
          continue;
        }
        if (status >= 300 && status != 400 && status != 413) {
          // Off, full, or the link was taken back: the files wait.
          _notBefore = DateTime.now().add(_pause);
          break;
        }
        await file.delete();
        if (status < 300) sent++;
      }
      if (refused && sent == 0) _notBefore = DateTime.now().add(_pause);
    } on IOException {
      // No network: the files wait.
    } finally {
      http.close(force: true);
    }
    return sent;
  }
}
