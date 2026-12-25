// Stand-in Nextcloud: files, folders with etags that move up the tree,
// checksums, chunked uploads, If-Match, quota and faults. In memory.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

class DavFile {
  DavFile(this.bytes, this.etag, this.modified, {this.checksum = true});
  final List<int> bytes;
  final String etag;
  final DateTime modified;
  bool checksum;
}

class Dav {
  Dav({this.root = '/remote.php/dav/files/alice/TyLogVault/'});
  final files = <String, DavFile>{};
  final folders = <String, String>{'': '"root0"'};
  final trash = <String, List<List<int>>>{}; // every text ever replaced here
  final chunks = <String, Map<String, List<int>>>{};
  var n = 0;
  int? quota;
  Duration skew = Duration.zero;
  bool offline = false;
  bool checksums = true;
  bool gzipGets = false;
  bool sendPutEtag = true;

  /// The file gets another etag right after a PUT was answered, as a rescan on
  /// the server does.
  bool moveAfterPut = false;

  /// Called per request: 'drop-before' (not applied), 'drop-after' (applied,
  /// answer lost), a status number, or null.
  String? Function(HttpRequest r, String path)? fault;
  FutureOr<void> Function(String method, String path)? before;
  late HttpServer server;

  /// The vault's folder, decoded.
  final String root;
  static const up = '/remote.php/dav/uploads/alice/';
  int get port => server.port;
  final log = <String>[];

  Future<void> start([int port = 0]) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    server.autoCompress = false;
    server.listen((r) async {
      try {
        await _handle(r);
      } catch (e, s) {
        stderr.writeln('DAV $e $s');
        try {
          r.response.statusCode = 500;
          await r.response.close();
        } catch (_) {}
      }
    });
  }

  String tag() => '"e${n++}-${Random().nextInt(1 << 30)}"';
  void touch(String path) {
    var at = path;
    while (true) {
      final i = at.lastIndexOf('/');
      at = i < 0 ? '' : at.substring(0, i);
      folders[at] = tag();
      if (at.isEmpty) return;
    }
  }

  void put(String path, List<int> bytes, {bool checksum = true}) {
    final old = files[path];
    if (old != null) trash.putIfAbsent(path, () => []).add(old.bytes);
    files[path] = DavFile(
      bytes,
      tag(),
      DateTime.now().toUtc().add(skew),
      checksum: checksum,
    );
    touch(path);
  }

  void remove(String path) {
    for (final p
        in files.keys
            .where((k) => k == path || k.startsWith('$path/'))
            .toList()) {
      trash.putIfAbsent(p, () => []).add(files[p]!.bytes);
      files.remove(p);
    }
    folders.removeWhere(
      (k, _) => k.isNotEmpty && (k == path || k.startsWith('$path/')),
    );
    touch(path);
  }

  int get used => files.values.fold(0, (a, f) => a + f.bytes.length);

  Future<void> _kill(HttpRequest r) async {
    final s = await r.response.detachSocket(writeHeaders: false);
    s.destroy();
  }

  Future<void> _handle(HttpRequest r) async {
    if (offline) return _kill(r);
    final dec = Uri.decodeComponent(r.uri.path);
    final full = dec.startsWith(root) ? dec.substring(root.length) : '';
    final path = full.endsWith('/') ? full.substring(0, full.length - 1) : full;
    final res = r.response;
    final f = fault?.call(r, path);
    final body = await r
        .fold<BytesBuilder>(BytesBuilder(copy: false), (b, x) => b..add(x))
        .then((b) => b.takeBytes());
    if (f == 'drop-before') return _kill(r);
    if (f != null && int.tryParse(f) != null) {
      res.statusCode = int.parse(f);
      await res.close();
      return;
    }
    await before?.call(r.method, path);
    log.add('${r.method} $path');
    final done = f == 'drop-after'
        ? () => _kill(r)
        : () async {
            await res.close();
          };
    String? h(String k) => r.headers.value(k);
    if (dec.startsWith(up)) {
      final parts = dec.substring(up.length).split('/');
      final id = parts[0];
      if (r.method == 'MKCOL') {
        res.statusCode = chunks.containsKey(id) ? 405 : 201;
        chunks.putIfAbsent(id, () => {});
      } else if (r.method == 'PUT') {
        if (chunks[id] == null) {
          res.statusCode = 404;
        } else {
          chunks[id]![parts[1]] = body;
          res.statusCode = 201;
        }
      } else if (r.method == 'MOVE') {
        final t = Uri.decodeComponent(
          Uri.parse(h('destination')!).path,
        ).substring(root.length);
        final ex = files[t];
        final im = RegExp(r'\(\[(.*)\]\)').firstMatch(h('if') ?? '')?.group(1);
        final all = [
          for (final k in (chunks[id] ?? {}).keys.toList()..sort())
            ...chunks[id]![k]!,
        ];
        if (chunks[id] == null) {
          res.statusCode = 404;
        } else if ((im != null && ex?.etag != im) ||
            (h('overwrite') == 'F' && ex != null)) {
          res.statusCode = 412;
        } else if (h('oc-checksum') != null &&
            h('oc-checksum') != 'SHA256:${sha256.convert(all)}') {
          res.statusCode = 400;
        } else if (quota != null && used + all.length > quota!) {
          res.statusCode = 507;
        } else {
          put(t, all);
          chunks.remove(id);
          res.statusCode = 201;
          res.headers.set('oc-etag', files[t]!.etag);
        }
      } else if (r.method == 'PROPFIND' || r.method == 'DELETE') {
        res.statusCode = 404;
      }
      return done();
    }
    if (!dec.startsWith(root) && '$dec/' != root) {
      res.statusCode = r.method == 'MKCOL' ? 405 : 404;
      return done();
    }
    switch (r.method) {
      case 'MKCOL':
        if (folders.containsKey(path) || files.containsKey(path)) {
          res.statusCode = 405;
        } else if (!folders.containsKey(
          path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '',
        )) {
          res.statusCode = 409;
        } else {
          folders[path] = tag();
          touch(path);
          res.statusCode = 201;
        }
      case 'PROPFIND':
        final depth = h('depth');
        final out = StringBuffer(
          '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">',
        );
        void fold(String p) => out.write(
          '<d:response><d:href>${Uri(path: '$root${p.isEmpty ? '' : '$p/'}')}</d:href><d:propstat><d:prop><d:getlastmodified>${HttpDate.format(DateTime.now())}</d:getlastmodified><d:getetag>${folders[p]}</d:getetag><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>',
        );
        void file(String p) {
          final x = files[p]!;
          out.write(
            '<d:response><d:href>${Uri(path: '$root$p')}</d:href><d:propstat><d:prop><d:getlastmodified>${HttpDate.format(x.modified)}</d:getlastmodified><d:getetag>${x.etag}</d:getetag><d:getcontentlength>${x.bytes.length}</d:getcontentlength><d:resourcetype/>${checksums && x.checksum ? '<oc:checksums><oc:checksum>SHA256:${sha256.convert(x.bytes)}</oc:checksum></oc:checksums>' : ''}</d:prop></d:propstat></d:response>',
          );
        }
        if (files.containsKey(path)) {
          file(path);
        } else if (folders.containsKey(path)) {
          fold(path);
          final pre = path.isEmpty ? '' : '$path/';
          bool inScope(String k) =>
              k != path &&
              k.startsWith(pre) &&
              (depth == 'infinity' ||
                  depth == '1' && !k.substring(pre.length).contains('/'));
          if (depth != '0') {
            for (final k in folders.keys.toList()) {
              if (k.isNotEmpty && inScope(k)) fold(k);
            }
            for (final k in files.keys.toList()) {
              if (inScope(k)) file(k);
            }
          }
        } else {
          res.statusCode = 404;
          return done();
        }
        out.write('</d:multistatus>');
        res.statusCode = 207;
        res.write(out);
      case 'GET':
        final x = files[path];
        if (x == null) {
          res.statusCode = path.isEmpty ? 405 : 404;
        } else {
          if (f == 'cut') {
            res.contentLength = x.bytes.length + 10;
            final s = await res.detachSocket(writeHeaders: true);
            s.add(x.bytes.sublist(0, x.bytes.length ~/ 2));
            await s.flush();
            s.destroy();
            return;
          }
          if (gzipGets && (h('accept-encoding') ?? '').contains('gzip')) {
            final z = gzip.encode(x.bytes);
            res.headers.set('etag', '"${x.etag.replaceAll('"', '')}-gzip"');
            res.headers.set('content-encoding', 'gzip');
            res.contentLength = z.length;
            res.add(z);
          } else {
            res.headers.set('etag', x.etag);
            res.contentLength = x.bytes.length;
            res.add(x.bytes);
          }
        }
      case 'PUT':
        final ex = files[path];
        final parent = path.contains('/')
            ? path.substring(0, path.lastIndexOf('/'))
            : '';
        final im = h('if-match');
        if (!folders.containsKey(parent)) {
          res.statusCode = 409;
        } else if ((im != null && im != ex?.etag) ||
            (h('if-none-match') == '*' && ex != null)) {
          res.statusCode = 412;
        } else if (quota != null &&
            used - (ex?.bytes.length ?? 0) + body.length > quota!) {
          res.statusCode = 507;
        } else {
          put(path, body, checksum: h('oc-checksum') != null);
          res.statusCode = ex == null ? 201 : 204;
          if (sendPutEtag) {
            res.headers.set('OC-Etag', files[path]!.etag.replaceAll('"', ''));
          }
          res.headers.set('X-Hash-SHA256', sha256.convert(body).toString());
          if (moveAfterPut) put(path, body);
        }
      case 'MOVE':
        final src = files[path];
        final t = Uri.decodeComponent(
          Uri.parse(h('destination')!).path,
        ).substring(root.length);
        final tp = t.contains('/') ? t.substring(0, t.lastIndexOf('/')) : '';
        final im = h('if-match');
        if (src == null) {
          res.statusCode = 404;
        } else if ((im != null && im != src.etag) ||
            (h('overwrite') == 'F' && files.containsKey(t))) {
          res.statusCode = 412;
        } else if (!folders.containsKey(tp)) {
          res.statusCode = 409;
        } else {
          files.remove(path);
          files[t] = src;
          touch(path);
          touch(t);
          res.statusCode = 201;
          res.headers.set('OC-Etag', src.etag);
        }
      case 'DELETE':
        final im = h('if-match');
        if (!files.containsKey(path) && !folders.containsKey(path)) {
          res.statusCode = 404;
        } else if (im != null && files[path]?.etag != im) {
          res.statusCode = 412;
        } else {
          remove(path);
          res.statusCode = 204;
        }
      default:
        res.statusCode = 405;
    }
    return done();
  }
}
