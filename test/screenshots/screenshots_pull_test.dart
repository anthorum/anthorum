import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/screenshots_pull.dart';

/// A file for which the server gives no date.
final _noDate = DateTime.utc(1970);

/// A tiny Nextcloud: serves [files] (path under the user's files root ->
/// bytes, with an optional modified time) over PROPFIND Depth 1 and GET.
Future<(HttpServer, List<String>)> _fakeDav(
  Map<String, (List<int>, DateTime)> files,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final log = <String>[];
  const prefix = '/remote.php/dav/files/me/';
  server.listen((request) async {
    final path = Uri.decodeComponent(request.uri.path);
    log.add('${request.method} $path');
    final rel = path.substring(prefix.length);
    if (request.method == 'MKCOL') {
      request.response.statusCode = 201;
      await request.response.close();
      return;
    }
    if (request.method == 'PUT') {
      final bytes = <int>[];
      await request.forEach(bytes.addAll);
      files[rel] = (bytes, DateTime.now().toUtc());
      request.response.statusCode = 201;
      await request.response.close();
      return;
    }
    if (request.method == 'GET') {
      final file = files[rel];
      request.response.statusCode = file == null ? 404 : 200;
      if (file != null) request.response.add(file.$1);
      await request.response.close();
      return;
    }
    // PROPFIND: the folder itself plus its direct children.
    final folder = rel.endsWith('/') ? rel : '$rel/';
    final children = <String, (List<int>, DateTime)?>{};
    for (final entry in files.entries) {
      if (!entry.key.startsWith(folder)) continue;
      final rest = entry.key.substring(folder.length);
      final slash = rest.indexOf('/');
      if (slash == -1) {
        children[entry.key] = entry.value;
      } else {
        children['$folder${rest.substring(0, slash + 1)}'] = null;
      }
    }
    if (children.isEmpty) {
      request.response.statusCode = 404;
      await request.response.close();
      return;
    }
    String response(String rel, (List<int>, DateTime)? file) =>
        '<d:response><d:href>${Uri.encodeFull('$prefix$rel')}</d:href>'
        '<d:propstat><d:prop>'
        '${file == null ? '<d:resourcetype><d:collection/></d:resourcetype>' : '<d:resourcetype/><d:getcontentlength>${file.$1.length}</d:getcontentlength>${file.$2 == _noDate ? '' : '<d:getlastmodified>${HttpDate.format(file.$2)}</d:getlastmodified>'}'}'
        '</d:prop></d:propstat></d:response>';
    request.response.statusCode = 207;
    request.response.write(
      '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">'
      '${response(folder, null)}'
      '${children.entries.map((e) => response(e.key, e.value)).join()}'
      '</d:multistatus>',
    );
    await request.response.close();
  });
  return (server, log);
}

NextcloudConfig _config(HttpServer server) => NextcloudConfig(
  serverUrl: 'http://127.0.0.1:${server.port}',
  username: 'me',
  password: 'secret',
);

void main() {
  late Directory local;
  setUp(() async => local = await Directory.systemTemp.createTemp('pull'));
  tearDown(() => local.delete(recursive: true));

  test(
    'mirrors new pictures, never a script beside them, never deletes',
    () async {
      final old = DateTime.utc(2026, 1, 1);
      final fresh = DateTime.utc(2026, 12, 11, 21);
      final (server, log) = await _fakeDav({
        'InstantUpload/Screenshots/Screenshot_1.png': ([1, 2, 3], fresh),
        'InstantUpload/Screenshots/Screenshot old.jpg': ([4], old),
        'InstantUpload/Screenshots/ollama_ocr.py': ('print(1)'.codeUnits, old),
        'InstantUpload/Screenshots/org.anthorum.screenshots.log': ([9], fresh),
        'InstantUpload/Screenshots/2026/12/Screenshot_2.png': ([5, 6], fresh),
        'TyLogVault/notes/a.typ': ([7], fresh),
      });
      addTearDown(server.close);
      File('${local.path}/keep.png').writeAsBytesSync([0]);

      final result = await pullScreenshotUploads(
        _config(server),
        local,
        imagesSince: DateTime.utc(2026, 12, 1),
      );

      expect(result.downloaded..sort(), [
        '2026/12/Screenshot_2.png',
        'Screenshot_1.png',
      ]);
      expect(File('${local.path}/Screenshot_1.png').readAsBytesSync(), [
        1,
        2,
        3,
      ]);
      expect(
        File(
          '${local.path}/2026/12/Screenshot_2.png',
        ).lastModifiedSync().toUtc(),
        fresh,
      );
      expect(File('${local.path}/Screenshot old.jpg').existsSync(), isFalse);
      expect(File('${local.path}/keep.png').existsSync(), isTrue);
      expect(log.where((l) => l.contains('TyLogVault')), isEmpty);
      expect(
        log.where((l) => !l.startsWith('GET') && !l.startsWith('PROPFIND')),
        isEmpty,
      );

      // A second pass fetches nothing.
      final again = await pullScreenshotUploads(
        _config(server),
        local,
        imagesSince: DateTime.utc(2026, 12, 1),
      );
      expect(again.downloaded, isEmpty);
    },
  );

  test('without a date, a changed picture of the same size comes', () async {
    const picture = 'InstantUpload/Screenshots/Screenshot_1.png';
    final files = {
      picture: ([1, 2, 3], _noDate),
    };
    final (server, _) = await _fakeDav(files);
    addTearDown(server.close);
    Future<List<String>> pull() async =>
        (await pullScreenshotUploads(_config(server), local)).downloaded;
    expect(await pull(), ['Screenshot_1.png']);
    expect(await pull(), isEmpty);
    files[picture] = ([1, 2, 4], _noDate);
    expect(await pull(), ['Screenshot_1.png']);
    expect(File('${local.path}/Screenshot_1.png').readAsBytesSync(), [1, 2, 4]);
    expect(local.listSync(), hasLength(1));
  });

  test('a missing upload folder is an empty pull', () async {
    final (server, _) = await _fakeDav({
      'TyLogVault/notes/a.typ': ([7], DateTime.utc(2026)),
    });
    addTearDown(server.close);
    final result = await pullScreenshotUploads(_config(server), local);
    expect(result.listed, 0);
  });

  test('new images start backfill only when the scripts are there', () async {
    final (server, _) = await _fakeDav({
      'InstantUpload/Screenshots/Screenshot_1.png': ([1], DateTime.utc(2026)),
    });
    addTearDown(server.close);
    final starts = <String>[];
    var allowed = false;
    Future<ScreenshotsPullResult?> run() => pullAndProcessScreenshots(
      config: _config(server),
      vault: 'V',
      folder: local.path,
      allowed: (_) async => allowed,
      uv: () async => 'uv',
      start: (uv, folder, vault, _) async => starts.add(vault),
    );
    expect(await run(), isNull);
    expect(starts, isEmpty);
    File('${local.path}/backfill.py').writeAsStringSync('');
    File('${local.path}/Screenshot_1.png').deleteSync();
    // The scripts are there, but nobody on this device said yes.
    expect(await run(), isNull);
    expect(starts, isEmpty);
    allowed = true;
    File('${local.path}/Screenshot_1.png').deleteSync();
    expect((await run())!.downloaded, ['Screenshot_1.png']);
    expect(starts, ['V']);
  });

  test(
    'the hash of the scripts changes with every file that can run',
    () async {
      Future<String?> hash() => screenshotScriptsHash(local.path);
      File file(String path) =>
          File('${local.path}/$path')..parent.createSync(recursive: true);
      file('helper.py').writeAsStringSync('1');
      expect(await hash(), isNull);
      file('backfill.py').writeAsStringSync('1');
      final seen = <String?>{await hash()};
      for (final path in [
        'helper.py',
        'pyproject.toml',
        'lib/json.py',
        'x.so',
      ]) {
        file(path).writeAsStringSync('2');
        expect(seen.add(await hash()), isTrue, reason: path);
      }
      // Pictures, logs, results and what uv makes are not part of it.
      for (final path in [
        '2026/12/a.png',
        'run.log',
        'state.json',
        '.venv/a.py',
      ]) {
        file(path).writeAsStringSync('2');
        expect(seen.add(await hash()), isFalse, reason: path);
      }
    },
  );

  test('a device sends its own new screenshots to the inbox once', () async {
    final files = <String, (List<int>, DateTime)>{};
    final (server, log) = await _fakeDav(files);
    addTearDown(server.close);
    final shots = await Directory.systemTemp.createTemp('shots');
    addTearDown(() => shots.delete(recursive: true));
    final since = DateTime(2026, 12, 13);
    File('${shots.path}/Screenshot new.png')
      ..writeAsBytesSync([1, 2])
      ..setLastModifiedSync(DateTime(2026, 12, 14, 9));
    File('${shots.path}/Screenshot old.png')
      ..writeAsBytesSync([3])
      ..setLastModifiedSync(DateTime(2026, 11, 2));
    File('${shots.path}/notes.txt').writeAsStringSync('x');

    Future<List<String>> send() => sendOwnScreenshots(
      config: _config(server),
      sources: [
        (dir: shots, namedOnly: false),
        (dir: Directory('${shots.path}/missing'), namedOnly: false),
      ],
      since: since,
    );
    expect(await send(), ['2026/12/Screenshot new.png']);
    expect(files.keys, [
      'InstantUpload/Screenshots/2026/12/Screenshot new.png',
    ]);
    expect(files.values.single.$1, [1, 2]);
    expect(log.where((l) => l.startsWith('DELETE')), isEmpty);

    // Already in the inbox: not sent again, and the host's pull gets it.
    expect(await send(), isEmpty);
    final pulled = await pullScreenshotUploads(
      _config(server),
      local,
      imagesSince: since,
    );
    expect(pulled.downloaded, ['2026/12/Screenshot new.png']);
  });

  test('with no login, shots go to the Nextcloud client folder', () async {
    final shots = await Directory.systemTemp.createTemp('desk');
    addTearDown(() => shots.delete(recursive: true));
    final at = DateTime(2026, 12, 14, 9);
    for (final name in [
      'Screenshot 2026-12-14 at 09.00.00.png',
      'Снимок экрана 2026-12-14 в 09.01.00.png',
      '2026-12-14_09-02-00.png',
      'holiday.png',
    ]) {
      File('${shots.path}/$name')
        ..writeAsBytesSync([1])
        ..setLastModifiedSync(at);
    }
    Future<List<String>> send() => sendOwnScreenshots(
      clientFolder: local,
      sources: [(dir: shots, namedOnly: true)],
      since: DateTime(2026, 12, 13),
    );
    expect((await send())..sort(), [
      '2026/12/2026-12-14_09-02-00.png',
      '2026/12/Screenshot 2026-12-14 at 09.00.00.png',
      '2026/12/Снимок экрана 2026-12-14 в 09.01.00.png',
    ]);
    expect(File('${local.path}/2026/12/holiday.png').existsSync(), isFalse);
    expect(await send(), isEmpty);
  });

  test(
    'a picture copied halfway is copied again, another one is kept',
    () async {
      final shots = await Directory.systemTemp.createTemp('desk');
      addTearDown(() => shots.delete(recursive: true));
      final at = DateTime(2026, 12, 14, 9);
      for (final name in ['cut.png', 'other.png']) {
        File('${shots.path}/$name')
          ..writeAsBytesSync([1, 2, 3])
          ..setLastModifiedSync(at);
      }
      final sent = await Directory(
        '${local.path}/2026/12',
      ).create(recursive: true);
      File('${sent.path}/cut.png').writeAsBytesSync([1, 2]);
      File('${sent.path}/other.png').writeAsBytesSync([9, 9]);
      Future<List<String>> send() => sendOwnScreenshots(
        clientFolder: local,
        sources: [(dir: shots, namedOnly: false)],
        since: DateTime(2026, 12, 13),
      );
      expect(await send(), ['2026/12/cut.png']);
      expect(File('${sent.path}/cut.png').readAsBytesSync(), [1, 2, 3]);
      expect(File('${sent.path}/other.png').readAsBytesSync(), [9, 9]);
      expect(await send(), isEmpty);
      expect(sent.listSync(), hasLength(2));
    },
  );

  test('native screenshot folders per OS', () {
    String path(ScreenshotSource s) =>
        s.dir.path.replaceAll(Platform.pathSeparator, '/');
    final mac = nativeScreenshotSources('/Users/a', os: 'macos');
    expect(mac.map(path), ['/Users/a/Desktop']);
    expect(mac.single.namedOnly, isTrue);
    expect(
      nativeScreenshotSources(
        '/Users/a',
        os: 'macos',
        macLocation: '~/Pictures/Shots\n',
      ).map(path),
      ['/Users/a/Pictures/Shots'],
    );
    final pc = nativeScreenshotSources('C:/Users/b', os: 'windows');
    expect(pc.map(path), [
      'C:/Users/b/Pictures/Screenshots',
      'C:/Users/b/OneDrive/Pictures/Screenshots',
    ]);
    expect(pc.every((s) => !s.namedOnly), isTrue);
    final linux = nativeScreenshotSources(
      '/home/c',
      os: 'linux',
      xdgPictures: r'$HOME/Изображения',
    );
    expect(linux.map((s) => '${path(s)} ${s.namedOnly}'), [
      '/home/c/Изображения/Screenshots false',
      '/home/c/Pictures/Screenshots false',
      '/home/c/Изображения true',
      '/home/c/Pictures true',
      '/home/c true',
    ]);
    expect(
      xdgPicturesDir(
        '# x\nXDG_DESKTOP_DIR="\$HOME/Desktop"\n'
        'XDG_PICTURES_DIR="\$HOME/Pictures"\n',
      ),
      r'$HOME/Pictures',
    );
    // xfce4-screenshooter's default can be the invalid URI file:~/Pictures.
    for (final uri in [
      'file:~/Pictures',
      'file:///home/c/Pictures',
      '~/Pictures',
    ]) {
      final xfce = nativeScreenshotSources(
        '/home/c',
        os: 'linux',
        xfceDir: uri,
      );
      expect(xfce.map((s) => '${path(s)} ${s.namedOnly}'), [
        '/home/c/Pictures/Screenshots false',
        '/home/c/Pictures true',
        '/home/c true',
      ], reason: uri);
    }
    final shots = nativeScreenshotSources(
      '/home/c',
      os: 'linux',
      xfceDir: 'file:///home/c/My%20Shots',
    );
    expect(path(shots.first), '/home/c/My Shots/Screenshots');
    expect(
      xfceScreenshotDir('[General]\nscreenshot_dir=file:~/Pictures\n'),
      'file:~/Pictures',
    );
    expect(xfceScreenshotDir('[General]\naction=1\n'), isNull);
  });

  test('host and cut-off helpers', () {
    expect(screenshotsHostIsHere('DESKTOP-X', 'both', 'desktop-x'), isTrue);
    expect(screenshotsHostIsHere('DESKTOP-X', 'off', 'desktop-x'), isFalse);
    expect(screenshotsHostIsHere(null, 'both', 'desktop-x'), isFalse);
    expect(screenshotsHostIsHere('Mac', 'both', 'desktop-x'), isFalse);
    expect(
      screenshotsPullSince({'last_run': '2026-12-11T10:20:58+00:00'}),
      DateTime.utc(2026, 12, 10, 10, 20, 58),
    );
    expect(screenshotsPullSince(null), isNull);
  });

  test('the screenshots host round-trips in ai.json', () {
    final task = AiServerTask.fromJson({'mode': 'both', 'host': 'PC'});
    expect(task.host, 'PC');
    expect(task.toJson()['host'], 'PC');
    expect(task.copyWith(host: null).toJson().containsKey('host'), isFalse);
  });
}
