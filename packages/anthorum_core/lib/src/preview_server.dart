import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'typst_engine.dart';

/// A live preview of one Typst file in the browser, rendered by
/// `anthorum-engine`.
///
/// The page polls [version] and redraws when it changes. A click on a page
/// asks the engine where it came from and hands that to [onJump] (the editor
/// opens the source there; `anthorum preview` prints `path:line:column`).
class PreviewServer {
  PreviewServer._(this._engine, this.path, this._server, this.onJump) {
    _server.listen(_serve);
  }

  final TypstEngine _engine;

  /// The main file being previewed (absolute path).
  final String path;
  final HttpServer _server;

  /// Called with the engine's answer to a click: `{path, line, character}`,
  /// `{url}` or `{page, x, y}`.
  final void Function(Map<String, Object?> jump)? onJump;

  var _version = 0;
  var _pages = const <Object?>[];
  var _diagnostics = const <Object?>[];
  List<Object?> _highlight = const [];
  Future<void>? _rendering;
  var _again = false;

  /// Starts on a free port of 127.0.0.1 (or [port]) and renders once.
  static Future<PreviewServer> start(
    TypstEngine engine,
    String path, {
    int port = 0,
    void Function(Map<String, Object?> jump)? onJump,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final preview = PreviewServer._(engine, path, server, onJump);
    try {
      await preview.refresh();
    } catch (_) {
      // Nobody gets a handle to close it with.
      await preview.close();
      rethrow;
    }
    return preview;
  }

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/');

  int get version => _version;

  /// The diagnostics of the last render (engine format).
  List<Object?> get diagnostics => _diagnostics;

  /// Renders again. Calls that arrive while a render runs are folded into
  /// one more render afterwards, so fast typing costs at most two.
  Future<void> refresh() {
    if (_rendering != null) {
      _again = true;
      return _rendering!;
    }
    return _rendering = _render().whenComplete(() => _rendering = null);
  }

  Future<void> _render() async {
    do {
      _again = false;
      final Object? result;
      try {
        result = await _engine.request({'op': 'render', 'path': path});
      } on StateError catch (error) {
        // The first render: nothing to keep, so start fails.
        if (_version == 0) rethrow;
        // Stopped or silent: the last good pages stay, the banner says why.
        _diagnostics = [
          {'severity': 'error', 'message': error.message},
        ];
        _version++;
        continue;
      }
      if (result is Map) {
        final pages = result['pages'] as List? ?? const [];
        // A broken edit keeps the last good pages on screen, like a compiler
        // watch: the error shows in the banner instead.
        if (pages.isNotEmpty) _pages = pages;
        _diagnostics = result['diagnostics'] as List? ?? const [];
        _version++;
      }
    } while (_again);
  }

  /// Marks where the editor cursor is (from the engine's `locate`).
  void highlight(List<Object?> positions) {
    _highlight = positions;
    _version++;
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      switch ((request.method, request.uri.path)) {
        case ('GET', '/'):
          response.headers.contentType = ContentType.html;
          response.write(_page);
        case ('GET', '/version'):
          _json(response, {'version': _version});
        case ('GET', '/pages'):
          _json(response, {
            'version': _version,
            'pages': _pages,
            'errors': [
              for (final d in _diagnostics.cast<Map>())
                if (d['severity'] == 'error') d,
            ],
            'highlight': _highlight,
          });
        case ('POST', '/jump'):
          final body =
              jsonDecode(await utf8.decoder.bind(request).join())
                  as Map<String, Object?>;
          final jump = await _engine.request({
            'op': 'jump',
            'path': path,
            'page': body['page'],
            'x': body['x'],
            'y': body['y'],
          });
          if (jump is Map) onJump?.call(jump.cast<String, Object?>());
          _json(response, jump);
        default:
          response.statusCode = HttpStatus.notFound;
      }
    } on Object catch (error) {
      response.statusCode = HttpStatus.internalServerError;
      response.write('$error');
    }
    await response.close();
  }

  static void _json(HttpResponse response, Object? value) {
    response.headers.contentType = ContentType.json;
    response.headers.set('Cache-Control', 'no-store');
    response.write(jsonEncode(value));
  }

  static const _page = '''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Anthorum preview</title>
<style>
  body { margin: 0; background: #e8e6e1; font: 13px system-ui, sans-serif; }
  #errors { position: sticky; top: 0; z-index: 2; background: #b3261e; color: #fff;
            padding: 6px 12px; white-space: pre-wrap; display: none; }
  #pages { display: flex; flex-direction: column; align-items: center; gap: 16px; padding: 16px; }
  .page { position: relative; background: #fff; box-shadow: 0 1px 4px rgba(0,0,0,.25);
          width: min(100%, 900px); cursor: text; }
  .page svg { display: block; width: 100%; height: auto; }
  .mark { position: absolute; width: 3px; height: 1.2em; background: #2f6fde; pointer-events: none; }
  @media (prefers-color-scheme: dark) { body { background: #1d1d1f; } }
</style></head>
<body><div id="errors"></div><div id="pages"></div>
<script>
let shown = -1;
async function refresh() {
  try {
    const v = (await (await fetch('/version')).json()).version;
    if (v !== shown) {
      const data = await (await fetch('/pages')).json();
      shown = data.version;
      draw(data);
    }
  } catch (e) {}
  setTimeout(refresh, 300);
}
function draw(data) {
  const errors = document.getElementById('errors');
  errors.style.display = data.errors.length ? 'block' : 'none';
  errors.textContent = data.errors.map(e => e.message).join('\\n');
  const root = document.getElementById('pages');
  root.replaceChildren(...data.pages.map((p, i) => {
    const div = document.createElement('div');
    div.className = 'page';
    div.innerHTML = p.svg;
    div.onclick = ev => {
      const r = div.getBoundingClientRect();
      fetch('/jump', { method: 'POST', body: JSON.stringify({
        page: i + 1,
        x: (ev.clientX - r.left) / r.width * p.width,
        y: (ev.clientY - r.top) / r.height * p.height,
      }) }).then(r => r.json()).then(j => {
        if (j && j.url) window.open(j.url, '_blank');
        if (j && j.page) root.children[j.page - 1]?.scrollIntoView();
      });
    };
    return div;
  }));
  for (const h of data.highlight || []) {
    const div = root.children[h.page - 1];
    if (!div) continue;
    const p = data.pages[h.page - 1];
    const mark = document.createElement('div');
    mark.className = 'mark';
    mark.style.left = (h.x / p.width * 100) + '%';
    mark.style.top = (h.y / p.height * 100) + '%';
    mark.style.transform = 'translateY(-100%)';
    div.appendChild(mark);
    mark.scrollIntoView({ block: 'center', behavior: 'smooth' });
  }
}
refresh();
</script></body></html>
''';
}
