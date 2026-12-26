import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/partial_files.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// A line between two devices that breaks: it closes every connection once
/// [breakAfter] more bytes went through in one direction.
class _Line {
  _Line(this._target);

  final int _target;
  final _open = <Socket>{};
  final _dead = <Socket>{};
  late final ServerSocket _server;
  int up = 0;
  int down = 0;
  int? breakAfter;
  var breaks = 0;

  int get port => _server.port;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((near) async {
      final far = await Socket.connect(InternetAddress.loopbackIPv4, _target);
      _open.addAll([near, far]);
      _pipe(near, far, (n) => up += n);
      _pipe(far, near, (n) => down += n);
    });
  }

  void _pipe(Socket from, Socket to, void Function(int) count) {
    unawaited(to.done.then((_) {}, onError: (_) {}));
    from.listen(
      (data) {
        if (_dead.contains(to)) return;
        count(data.length);
        final left = breakAfter;
        if (left != null) {
          breakAfter = left - data.length;
          if (left <= data.length) {
            breakAfter = null;
            breaks++;
            _dead.addAll([from, to]);
            // What is on its way still arrives, then the line is dead.
            to.add(data);
            unawaited(
              to.flush().catchError((_) {}).whenComplete(() {
                for (final socket in _open) {
                  socket.destroy();
                }
                _open.clear();
              }),
            );
            return;
          }
        }
        to.add(data);
      },
      onDone: to.destroy,
      onError: (_) => to.destroy(),
    );
  }

  Future<void> close() async {
    for (final socket in _open) {
      socket.destroy();
    }
    await _server.close();
  }
}

class _EarlierServer extends VaultDavServer {
  _EarlierServer({required super.storage, super.password});

  @override
  Future<void> handle(HttpRequest request) async {
    if (!request.uri.path.startsWith(VaultDavServer.uploadPath)) {
      return super.handle(request);
    }
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }
}

void main() {
  const size = 12 * 1024 * 1024;
  const path = 'assets/film.bin';
  final bytes = Uint8List(size);
  final random = Random(1);
  for (var i = 0; i < size; i++) {
    bytes[i] = random.nextInt(256);
  }

  late Directory root;
  late Vault here;
  late Vault there;
  late _Line line;
  late NextcloudConfig config;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('big-file-');
    addTearDown(() => deleteTempDir(root));
    final folder = PartialFiles.folder;
    PartialFiles.folder = () async => Directory('${root.path}/partial');
    addTearDown(() => PartialFiles.folder = folder);
    here = Vault(await Directory('${root.path}/here').create());
    there = Vault(await Directory('${root.path}/there').create());
    await here.ensureCreated();
    await there.ensureCreated();
    final server = VaultDavServer(
      storage: there.storage,
      password: 'secret',
      generation: there.writeGeneration,
    );
    line = _Line(await server.start());
    addTearDown(server.close);
    await line.start();
    addTearDown(line.close);
    config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:${line.port}${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
    );
    await NextcloudSync(config).sync(here);
    line
      ..up = 0
      ..down = 0;
  });

  List<File> waiting() => [
    ...Directory(
      '${root.path}/partial',
    ).listSync(recursive: true).whereType<File>(),
  ];

  test('a big file sent to a paired device goes on after a break', () async {
    await here.storage.writeBytes(path, bytes);
    line.breakAfter = size * 2 ~/ 3;
    await NextcloudSync(config).sync(here);
    expect(line.breaks, 1);
    expect(await there.storage.readBytes(path), bytes);
    // From zero again it would be 20 MB.
    expect(line.up, lessThan(size * 1.4));
    expect(waiting(), isEmpty);
  });

  test(
    'a big file fetched from a paired device goes on after a break',
    () async {
      await there.storage.writeBytes(path, bytes);
      line.breakAfter = size * 2 ~/ 3;
      await NextcloudSync(config).sync(here);
      expect(line.breaks, 1);
      expect(await here.storage.readBytes(path), bytes);
      expect(line.down, lessThan(size * 1.4));
      expect(waiting(), isEmpty);
    },
  );

  test('a part that is not the file is thrown away, not written', () async {
    await here.storage.writeBytes(path, bytes);
    final part = await PartialFiles.of('peer', await here.storage.hash(path));
    await part.writeAsBytes(Uint8List(size ~/ 2));
    await expectLater(NextcloudSync(config).sync(here), throwsA(anything));
    expect(await there.storage.exists(path), isFalse);
    expect(waiting(), isEmpty);
    await NextcloudSync(config).sync(here);
    expect(await there.storage.readBytes(path), bytes);
  });

  test('the oldest file still on its way is the one named', () async {
    await here.storage.writeBytes(path, bytes);
    for (var i = 0; i < 12; i++) {
      await here.storage.writeText('notes/small$i.typ', 'Small $i');
    }
    final named = <String?>[];
    await NextcloudSync(
      config,
      onProgress: (stage, path) {
        if (stage.startsWith('sync-file')) named.add(path);
      },
    ).sync(here);
    final first = named.indexOf(path);
    expect(first, isNonNegative);
    expect(named.where((name) => name != path), isNotEmpty);
    // Once it has arrived, small files may still be on their way.
    final last = named.lastIndexOf(path);
    expect(last, greaterThan(first));
    expect(named.sublist(first, last + 1).toSet(), {path});
  });

  test('an earlier version on the other device gets the file whole', () async {
    final server = _EarlierServer(storage: there.storage, password: 'secret');
    final port = await server.start();
    addTearDown(server.close);
    await here.storage.writeBytes(path, bytes);
    await NextcloudSync(
      NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
        username: 'peer',
        password: 'secret',
        kind: 'peer',
        peerId: config.peerId,
      ),
    ).sync(here);
    expect(await there.storage.readBytes(path), bytes);
  });
}
