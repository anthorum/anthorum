import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_ui/http_limits.dart' show basicAuth;
import 'nextcloud_sync.dart';

/// A calendar file on the person's Nextcloud and the public link that shows
/// it to Google Calendar and Outlook. Kept on the device that made it, never
/// in the synced settings: whoever has [url] can read the calendar.
class CalendarLink {
  const CalendarLink({
    required this.shareId,
    required this.url,
    required this.path,
    required this.account,
    this.ends,
    this.digest = '',
  });

  final String shareId;
  final String url;

  /// The file, from the top of the person's Nextcloud.
  final String path;

  /// The Nextcloud the link was made on; no other account can change it.
  final String account;

  /// The day the server ends the link, when its rules set one.
  final String? ends;

  /// Of the text last sent, so an unchanged calendar is not sent again.
  final String digest;

  CalendarLink sent(String digest) => CalendarLink(
    shareId: shareId,
    url: url,
    path: path,
    account: account,
    ends: ends,
    digest: digest,
  );

  Map<String, Object?> toJson() => {
    'shareId': shareId,
    'url': url,
    'path': path,
    'account': account,
    if (ends != null) 'ends': ends,
    'digest': digest,
  };

  static CalendarLink? fromJson(Object? json) {
    if (json is! Map) return null;
    final [shareId, url, path, account] = [
      for (final key in ['shareId', 'url', 'path', 'account']) json[key],
    ];
    if (shareId is! String ||
        url is! String ||
        path is! String ||
        account is! String) {
      return null;
    }
    return CalendarLink(
      shareId: shareId,
      url: url,
      path: path,
      account: account,
      ends: json['ends'] as String?,
      digest: json['digest'] as String? ?? '',
    );
  }
}

/// [error] in words for the Calendars page.
String calendarLinkReason(Object error) => switch (error) {
  StateError(:final message) => message,
  HttpException(:final message) => message,
  FormatException(:final message) => message,
  IOException() || TimeoutException() => 'Nextcloud did not answer',
  _ => '$error',
};

/// Makes, updates and removes a [CalendarLink] (WebDAV for the file, the OCS
/// Share API for the link).
class CalendarLinkServer {
  CalendarLinkServer(this.config, {Random? random})
    : _random = random ?? Random.secure();

  final NextcloudConfig config;
  final Random _random;

  static const _folder = 'Anthorum calendar';
  static const _timeout = Duration(seconds: 20);

  /// Only a Nextcloud account can make a link; a plain WebDAV server or a
  /// paired device can't.
  static bool canUse(NextcloudConfig? config) =>
      config != null && config.isReady && !config.isWebDav;

  Uri get _base {
    final server = Uri.parse(config.serverUrl.trim());
    return server.replace(
      path: server.path
          .split('/remote.php/')
          .first
          .replaceFirst(RegExp(r'/+$'), ''),
    );
  }

  String get account => '${config.username.trim()} $_base';

  Uri _file(String path) => _base.replace(
    pathSegments: [
      ..._base.pathSegments.where((s) => s.isNotEmpty),
      'remote.php',
      'dav',
      'files',
      config.username.trim(),
      ...path.split('/'),
    ],
  );

  Uri _shares([String? id]) => _base.replace(
    path:
        '${_base.path}/ocs/v2.php/apps/files_sharing/api/v1/shares'
        '${id == null ? '' : '/${Uri.encodeComponent(id)}'}',
    query: 'format=json',
  );

  Future<CalendarLink> create(String ics) async {
    final name = [
      for (var i = 0; i < 8; i++) _random.nextInt(16).toRadixString(16),
    ].join();
    final path = '$_folder/calendar-$name.ics';
    // 405: the folder is there already.
    await _send('MKCOL', _file(_folder), ok: {201, 405});
    await _put(path, ics);
    String? shareId;
    try {
      final answer = await _send(
        'POST',
        _shares(),
        ok: {200},
        type: 'application/x-www-form-urlencoded',
        body: Uri(
          queryParameters: {
            'path': '/$path',
            'shareType': '3',
            'permissions': '1',
          },
        ).query,
      );
      final data = (jsonDecode(answer) as Map)['ocs']['data'] as Map;
      shareId = '${data['id']}';
      final url = Uri.parse(data['url'] as String);
      if (url.scheme != 'https' && _base.scheme == 'https') {
        throw const FormatException('The server gave a link without https');
      }
      return CalendarLink(
        shareId: shareId,
        url: '${'$url'.replaceFirst(RegExp(r'/+$'), '')}/download',
        path: path,
        account: account,
        ends: (data['expiration'] as String?)?.split(' ').first,
      );
    } catch (_) {
      // Leave nothing readable behind. Deleting the file ends its link too.
      try {
        if (shareId != null) await _send('DELETE', _shares(shareId), ok: {200});
      } catch (_) {}
      try {
        await _send('DELETE', _file(path), ok: {204, 404});
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> update(CalendarLink link, String ics) {
    _mine(link);
    return _put(link.path, ics, replace: true);
  }

  /// Ends the link, then deletes the file. Throws while the link may still
  /// work, so the app never says it is off when it isn't. False when the link
  /// ended but its file, which only its owner can then read, is still there.
  Future<bool> remove(CalendarLink link) async {
    _mine(link);
    await _send('DELETE', _shares(link.shareId), ok: {200, 404});
    try {
      await _send('DELETE', _file(link.path), ok: {204, 404});
      return true;
    } catch (_) {
      return false;
    }
  }

  bool owns(CalendarLink link) => link.account == account;

  void _mine(CalendarLink link) {
    if (!owns(link)) {
      throw StateError('The link belongs to another Nextcloud account');
    }
  }

  Future<void> _put(String path, String ics, {bool replace = false}) => _send(
    'PUT',
    _file(path),
    ok: {200, 201, 204},
    type: 'text/calendar; charset=utf-8',
    body: ics,
    // A file deleted on the server took its link along: don't bring back a
    // file that no link shows.
    mustExist: replace,
  );

  Future<String> _send(
    String method,
    Uri uri, {
    required Set<int> ok,
    String? type,
    String? body,
    bool mustExist = false,
  }) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.openUrl(method, uri).timeout(_timeout);
      // The password goes to the configured server only.
      request.followRedirects = false;
      request.headers
        ..set('OCS-APIRequest', 'true')
        ..set(
          HttpHeaders.authorizationHeader,
          basicAuth(config.username, config.password),
        );
      if (mustExist) request.headers.set(HttpHeaders.ifMatchHeader, '*');
      if (body != null) {
        final bytes = utf8.encode(body);
        request.headers.set(HttpHeaders.contentTypeHeader, type!);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(_timeout);
      final text = await utf8.decoder.bind(response).join().timeout(_timeout);
      if (mustExist && response.statusCode == HttpStatus.preconditionFailed) {
        throw StateError(
          'the file was deleted on Nextcloud. Switch the link off and on',
        );
      }
      if (!ok.contains(response.statusCode)) {
        throw HttpException(
          _reason(text) ?? 'Nextcloud ${response.statusCode}',
        );
      }
      return text;
    } finally {
      client.close(force: true);
    }
  }

  /// Why the server refused, in its own words, such as "Public link sharing
  /// is disabled by the administrator".
  static String? _reason(String text) {
    try {
      final message = (jsonDecode(text) as Map)['ocs']['meta']['message'];
      return message is String && message.isNotEmpty ? message : null;
    } catch (_) {
      return null;
    }
  }
}
