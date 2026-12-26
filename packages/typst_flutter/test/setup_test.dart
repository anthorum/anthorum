import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../bin/setup.dart';

const _linux = [
  'libtypst_flutter_linux_x64.so',
  'libtypst_flutter_android_arm64.so',
  'libtypst_flutter_android_armv7.so',
  'libtypst_flutter_android_x64.so',
  'libtypst_flutter_android_x86.so',
];

void main() {
  late Directory root;
  late HttpServer server;
  late Map<String, List<int>> files;
  var slow = false;
  String? sums;

  setUp(() async {
    HttpOverrides.global = null; // flutter_test answers 400 to everything.
    root = Directory.systemTemp.createTempSync('typst_setup');
    files = {for (final name in _linux) name: utf8.encode('library $name')};
    sums = [
      for (final MapEntry(:key, :value) in files.entries)
        '${sha256.convert(value)}  $key\n',
    ].join();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final name = request.uri.pathSegments.last;
      final body = name == 'SHA256SUMS'
          ? (sums == null ? null : utf8.encode(sums!))
          : files[name];
      request.response.statusCode = body == null ? 404 : 200;
      // Never silent, and never done.
      while (slow && name != 'SHA256SUMS') {
        request.response.add([0]);
        try {
          await request.response.flush();
        } on Exception {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      request.response.add(body ?? const []);
      await request.response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    root.deleteSync(recursive: true);
  });

  Future<bool> run({
    bool noVerify = false,
    String platform = 'linux',
    Duration whole = const Duration(minutes: 1),
  }) => TypstSetup(
    SetupOptions(version: '9.9.9', noVerify: noVerify),
    baseUrl: 'http://127.0.0.1:${server.port}',
    packageRoot: root.path,
    platform: platform,
    whole: whole,
  ).run();

  File placed(String path) => File('${root.path}/$path');
  final library = '.typst_flutter_prebuilt/linux/libtypst_flutter.so';
  final stamp = '.typst_flutter_prebuilt/.version';

  test('checked libraries are installed and stamped', () async {
    expect(await run(), isTrue);
    expect(
      placed(library).readAsStringSync(),
      'library libtypst_flutter_linux_x64.so',
    );
    expect(placed(stamp).readAsStringSync(), '9.9.9');
  });

  test('a write that fails leaves the library that was there', () async {
    expect(await run(), isTrue);
    placed(stamp).deleteSync();
    // The place of the new file is taken, as a full disk would refuse it.
    final arm = '.typst_flutter_prebuilt/android/arm64-v8a';
    placed('$arm/libtypst_flutter.so').deleteSync();
    Directory('${root.path}/$arm/libtypst_flutter.so').createSync();
    File('${root.path}/$arm/libtypst_flutter.so/kept').createSync();
    expect(await run(), isFalse);
    expect(placed(stamp).existsSync(), isFalse);
    expect(Directory('${root.path}/$arm').listSync().map((e) => e.path), [
      '${root.path}/$arm/libtypst_flutter.so',
    ], reason: 'no part of the new one is left');
  });

  test('a library that is a folder is replaced as a whole', () async {
    const zip = 'libtypst_flutter_ios.xcframework.zip';
    final archive = Archive()
      ..addFile(ArchiveFile.string('typst_flutter.xcframework/new', 'new'));
    files['libtypst_flutter_macos.a'] = utf8.encode('mac');
    files[zip] = ZipEncoder().encode(archive);
    final ios = '.typst_flutter_prebuilt/ios';
    placed('$ios/typst_flutter.xcframework/old').createSync(recursive: true);
    expect(await run(noVerify: true, platform: 'macos'), isTrue);
    expect(
      Directory(
        '${root.path}/$ios',
      ).listSync(recursive: true).whereType<File>().map((f) => f.path),
      ['${root.path}/$ios/typst_flutter.xcframework/new'],
    );
  });

  test('a download that never ends is given up', () async {
    slow = true;
    addTearDown(() => slow = false);
    expect(await run(whole: const Duration(milliseconds: 200)), isFalse);
    expect(placed(library).existsSync(), isFalse);
  });

  test('without the checksum list nothing is installed', () async {
    for (final list in [null, '']) {
      sums = list;
      expect(await run(), isFalse);
      expect(placed(library).existsSync(), isFalse);
      expect(placed(stamp).existsSync(), isFalse);
    }
    expect(await run(noVerify: true), isTrue, reason: 'asked for in words');
  });

  test('a library the list does not name is not installed', () async {
    sums = sums!.replaceFirst('libtypst_flutter_linux_x64.so', 'other.so');
    expect(await run(), isFalse);
    expect(placed(library).existsSync(), isFalse);
  });

  test('a library that differs from the list is not installed', () async {
    files['libtypst_flutter_linux_x64.so'] = utf8.encode('something else');
    expect(await run(), isFalse);
    expect(placed(library).existsSync(), isFalse);
  });

  test(
    'a missing library is a failure, and the next run tries again',
    () async {
      final arm = files.remove('libtypst_flutter_android_arm64.so')!;
      expect(await run(), isFalse);
      expect(placed(stamp).existsSync(), isFalse);
      files['libtypst_flutter_android_arm64.so'] = arm;
      expect(await run(), isTrue);
      expect(placed(stamp).existsSync(), isTrue);
    },
  );
}
