import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'web_article.dart' show WebPage, WebPageUnreadable;

/// Where the browser button sends a page; the add-on names the same port
/// (`browser/background.js`).
const kWebClipPort = 29170;

/// What the app answers the button: `saved`, or `exists` when the address
/// has a note already. [title] is the note's.
typedef WebClipResult = ({String status, String title});

/// Listens on this computer only for the page a browser's Anthorum button
/// sends (`POST /page`, JSON with `url`, `title` and `html`).
///
/// It can only add an article; nothing in the vault can be read through it.
/// Requests must come from a browser add-on: a browser always states the
/// origin of a request, so a web page (whose origin is its site) is refused,
/// also when its name is made to point at this computer (the Host check).
class WebClipServer {
  WebClipServer._(this._server, this._onPage, this._limit) {
    _server.listen(_serve);
  }

  final HttpServer _server;
  final Future<WebClipResult> Function(WebPage page, String title) _onPage;

  /// For a page to arrive, and for a save before the next one starts.
  final Duration _limit;

  /// Pages are saved one after the other: a second press on the button must
  /// find the note of the first.
  Future<void> _last = Future.value();

  Future<WebClipResult> _save(WebPage page, String title) {
    final saved = _last.then((_) => _onPage(page, title));
    _last = saved
        .then<void>((_) {}, onError: (_) {})
        .timeout(_limit, onTimeout: () {});
    return saved;
  }

  static const maxBytes = 24 * 1024 * 1024;

  static Future<WebClipServer> start(
    Future<WebClipResult> Function(WebPage page, String title) onPage, {
    int port = kWebClipPort,
    Duration limit = const Duration(minutes: 5),
  }) async => WebClipServer._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, port),
    onPage,
    limit,
  );

  int get port => _server.port;

  Future<void> close() => _server.close(force: true);

  static final _addOnOrigin = RegExp(
    r'^(chrome|moz)-extension://[A-Za-z0-9-]+$',
  );

  Future<void> _serve(HttpRequest request) async {
    try {
      final origin = request.headers.value('origin') ?? '';
      if (!_addOnOrigin.hasMatch(origin) ||
          request.headers.value('host') != '127.0.0.1:$port') {
        return await _answer(request, HttpStatus.forbidden, 'Not an add-on');
      }
      // Firefox asks first when its user has not granted the address.
      request.response.headers
        ..set('Access-Control-Allow-Origin', origin)
        ..set('Access-Control-Allow-Headers', 'content-type');
      if (request.uri.path != '/page') {
        return await _answer(request, HttpStatus.notFound, 'Unknown address');
      }
      if (request.method == 'OPTIONS') {
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
        return;
      }
      if (request.method != 'POST') {
        return await _answer(request, HttpStatus.methodNotAllowed, 'POST only');
      }
      final bytes = BytesBuilder(copy: false);
      final clock = Stopwatch()..start();
      await for (final chunk in request.timeout(_limit)) {
        if (clock.elapsed > _limit) throw TimeoutException(null, _limit);
        if (bytes.length + chunk.length > maxBytes) {
          return await _answer(
            request,
            HttpStatus.requestEntityTooLarge,
            'The page is too large',
          );
        }
        bytes.add(chunk);
      }
      final Object? data;
      try {
        data = jsonDecode(utf8.decode(bytes.takeBytes()));
      } on FormatException {
        return await _answer(request, HttpStatus.badRequest, 'Not JSON');
      }
      if (data case {
        'url': final String url,
        'html': final String html,
      } when _isWebAddress(url)) {
        final title = data['title'];
        final result = await _save((
          url: url,
          html: html,
        ), title is String ? title : '');
        return await _json(request, HttpStatus.ok, {
          'status': result.status,
          'title': result.title,
        });
      }
      await _answer(request, HttpStatus.badRequest, 'Not a web page');
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('web clip', error, stack));
      try {
        await _answer(request, HttpStatus.unprocessableEntity, switch (error) {
          WebPageUnreadable(:final reason) => reason,
          // The app's own words, such as "No vault is open".
          StateError(:final message) => message,
          _ => errorText(error, doing: 'save the page'),
        });
      } catch (_) {
        // The browser closed the connection.
      }
    }
  }

  static bool _isWebAddress(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.isScheme('http') || uri.isScheme('https')) &&
        uri.host.isNotEmpty;
  }

  Future<void> _answer(HttpRequest request, int status, String error) =>
      _json(request, status, {'error': error});

  Future<void> _json(
    HttpRequest request,
    int status,
    Map<String, Object?> body,
  ) async {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await request.response.close();
  }
}
