// Feature: vaults
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:anthorum_core/storage.dart' show writeFileAtomic;
import 'package:anthorum_ui/http_limits.dart';

/// Where a report goes: the three parts of a Sentry address (DSN). Bugsink and
/// GlitchTip take the same address and the same reports.
class ReportAddress {
  const ReportAddress._(this.uri, this.key);

  /// Null when [dsn] is empty or not such an address.
  static ReportAddress? parse(String dsn) {
    final uri = Uri.tryParse(dsn);
    if (uri == null || uri.userInfo.isEmpty || uri.pathSegments.isEmpty) {
      return null;
    }
    final folders = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (folders.isEmpty || !uri.isScheme('https') && uri.host != '127.0.0.1') {
      return null;
    }
    final project = folders.removeLast();
    return ReportAddress._(
      uri.replace(
        userInfo: '',
        pathSegments: [...folders, 'api', project, 'envelope', ''],
      ),
      uri.userInfo.split(':').first,
    );
  }

  final Uri uri;
  final String key;
}

/// Reports that wait for the network, one file each, the oldest first.
class ReportQueue {
  ReportQueue(this.folder, this.address, {HttpClient Function()? client})
    : _client = client ?? limitedClient;

  /// More than this would be the same trouble again and again.
  static const mostWaiting = 50;
  static const keptFor = Duration(days: 30);

  final Directory folder;
  final ReportAddress address;
  final HttpClient Function() _client;
  Future<int>? _sending;
  DateTime? _notBefore;

  Future<void> add(Map<String, Object?> event) async {
    await folder.create(recursive: true);
    final waiting = await _waiting();
    for (final old in waiting.take(max(0, waiting.length - mostWaiting + 1))) {
      await old.delete();
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    await writeFileAtomic(
      File('${folder.path}/$now-${event['event_id']}.json'),
      utf8.encode(jsonEncode(event)),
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
    try {
      for (final file in waiting) {
        if (!allowed()) break;
        if (DateTime.now().difference(await file.lastModified()) > keptFor) {
          await file.delete();
          continue;
        }
        final Map<String, Object?> event;
        try {
          event = (jsonDecode(await file.readAsString()) as Map).cast();
        } on FormatException {
          await file.delete();
          continue;
        }
        final response = await sendWithin(
          http,
          'POST',
          address.uri,
          headers: {
            'content-type': 'application/x-sentry-envelope',
            'user-agent': 'anthorum',
            'x-sentry-auth':
                'Sentry sentry_version=7, sentry_client=anthorum/1, '
                'sentry_key=${address.key}',
          },
          body: envelope(event),
        );
        await textOf(response, address.uri);
        final status = response.statusCode;
        if (status == 429 || status >= 500) {
          _notBefore = DateTime.now().add(
            Duration(
              seconds:
                  (int.tryParse(response.headers.value('retry-after') ?? '') ??
                          600)
                      .clamp(60, 86400),
            ),
          );
          break;
        }
        // Refused for good: asking again would not change it.
        await file.delete();
        if (status < 300) sent++;
      }
    } on IOException {
      // No network: the files wait.
    } finally {
      http.close(force: true);
    }
    return sent;
  }
}

/// [event] as the body of one request.
String envelope(Map<String, Object?> event) {
  final id = event['event_id'];
  return '${jsonEncode({'event_id': id})}\n'
      '${jsonEncode({'type': 'event'})}\n'
      '${jsonEncode(event)}\n';
}
