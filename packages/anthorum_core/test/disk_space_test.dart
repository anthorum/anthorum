import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

DiskScan scan(Map<String, int> files, {int maxNodes = 20000, String at = ''}) =>
    buildDiskTree(
      'demo',
      listerOf([for (final e in files.entries) (path: e.key, size: e.value)]),
      rootPath: at,
      maxNodes: maxNodes,
    );

Map<String, String?> flags(DiskScan s) => {
  for (final f in s.tree.flagged) f.path: f.node.flag,
};

int count(SizeNode n) => n.children.fold(1, (s, c) => s + count(c));

void main() {
  test('Flutter, Rust and Python projects: what is made again', () {
    final s = scan({
      'app/pubspec.yaml': 1,
      'app/lib/main.dart': 10,
      'app/build/app.apk': 900,
      'app/.dart_tool/x': 50,
      'engine/Cargo.toml': 1,
      'engine/target/debug/engine': 700,
      'bot/bot.py': 5,
      'bot/__pycache__/bot.pyc': 20,
      'bot/env/pyvenv.cfg': 1,
      'bot/env/lib/site.py': 300,
    });
    expect(flags(s), {
      'app/build': 'build',
      'engine/target': 'build',
      'bot/env': 'build',
      'app/.dart_tool': 'build',
      'bot/__pycache__': 'cache',
    });
    expect(s.tree.root.size, 1988);
    expect(s.files, 10);
  });

  test('a build or target folder with no project beside it is nobody\'s', () {
    final s = scan({'house/build/plan.pdf': 9, 'archery/target/a.jpg': 9});
    expect(flags(s), isEmpty);
  });

  test('trash, caches, installers and marked caches', () {
    final s = scan({
      '.Trash/old.mov': 10,
      'Library/Caches/browser/a': 20,
      'Downloads/tool.dmg': 30,
      'Downloads/photo.jpg': 31,
      'work/tool.dmg': 32,
      'work/out/CACHEDIR.TAG': 1,
      'work/out/deep/a': 40,
      'work/.DS_Store': 2,
    });
    expect(flags(s), {
      'work/out': 'cache',
      'Downloads/tool.dmg': 'trash',
      'Library/Caches': 'cache',
      '.Trash': 'trash',
      'work/.DS_Store': 'trash',
    });
  });

  test('a scan that starts inside a known folder still knows it', () {
    expect(flags(scan({'Caches/a': 5}, at: '/Users/ada/Library')), {
      'Caches': 'cache',
    });
  });

  test('every byte stays counted when small things are summed', () {
    final s = scan({
      for (var i = 0; i < 300; i++)
        for (var j = 0; j < 150; j++) 'd$i/f$j': i * j + 1,
      'p/package.json': 1,
      'p/node_modules/a': 5000000,
    }, maxNodes: 500);
    expect(count(s.tree.root), lessThanOrEqualTo(500));
    void check(SizeNode n) {
      if (n.children.isEmpty) return;
      expect(n.children.fold(0, (s, c) => s + c.size), n.size, reason: n.name);
      n.children.forEach(check);
    }

    check(s.tree.root);
    expect(flags(s), {'p/node_modules': 'build'});
  });

  test('reads a real folder, does not follow links, changes nothing', () {
    final dir = Directory.systemTemp.createTempSync('disk_space');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/a/b.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('12345');
    if (!Platform.isWindows) Link('${dir.path}/loop').createSync(dir.path);
    final s = scanDiskSpace(dir.path);
    expect(s.tree.root.size, 5);
    expect(s.files, 1);
    expect(s.unread, 0);
    expect(File('${dir.path}/a/b.txt').readAsStringSync(), '12345');
    expect(
      () => scanDiskSpace('${dir.path}/none'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a sparse file counts the room it takes', () {
    final dir = Directory.systemTemp.createTempSync('disk_space');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/disk.img').openSync(mode: FileMode.write)
      ..truncateSync(1 << 30)
      ..closeSync();
    expect(scanDiskSpace(dir.path).tree.root.size, lessThan(1 << 20));
  }, skip: Platform.isWindows ? 'no du' : null);

  test('sizes and free space in words', () {
    expect(sizeInWords(0), '0 bytes');
    expect(sizeInWords(999), '999 bytes');
    expect(sizeInWords(1500), '1.5 KB');
    expect(sizeInWords(2000000), '2 MB');
    expect(sizeInWords(999999), '1 MB');
    expect(sizeInWords(14200000000), '14 GB');
    expect(
      parseDf(
        'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
        '/dev/disk1 1000 400 600 40% /\n',
      ),
      (free: 600 * 1024, total: 1000 * 1024),
    );
    // Android's answer when it counts in halves.
    expect(
      parseDf(
        'Filesystem 512-blocks Used Available Capacity Mounted on\n'
        '/dev/fuse 1000 400 600 40% /storage/emulated\n',
      ),
      (free: 600 * 512, total: 1000 * 512),
    );
    expect(parseDf('nothing'), isNull);
  });

  test('the text names the largest things and what is flagged', () {
    final text = diskSpaceText(
      scan({'web/package.json': 1, 'web/node_modules/a': 5000, 'a.mov': 9000}),
    );
    expect(text, contains('9 KB  a.mov'));
    expect(text, contains('build  web/node_modules: Installed again'));
    expect(text, contains('nothing was deleted'));
  });
}
