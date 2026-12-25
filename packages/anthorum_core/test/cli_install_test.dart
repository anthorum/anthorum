@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/anthorum_core.dart' as core;
import 'package:test/test.dart';

/// The folder [path] can be filled but not renamed.
base class _LockedNew extends IOOverrides {
  _LockedNew(this.path);
  final String path;

  @override
  Directory createDirectory(String path) {
    final folder = super.createDirectory(path);
    return path == this.path ? _Locked(folder) : folder;
  }
}

class _Locked implements Directory {
  _Locked(this._folder);
  final Directory _folder;

  @override
  String get path => _folder.path;
  @override
  bool existsSync() => _folder.existsSync();
  @override
  void createSync({bool recursive = false}) =>
      _folder.createSync(recursive: recursive);
  @override
  void deleteSync({bool recursive = false}) =>
      _folder.deleteSync(recursive: recursive);
  @override
  Directory renameSync(String to) => throw FileSystemException('in use', path);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('cli_install'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Directory bundle(String version) {
    final dir = Directory('${tmp.path}/bundle')..createSync();
    File('${dir.path}/VERSION').writeAsStringSync('$version\n');
    File('${dir.path}/anthorum').writeAsStringSync('v$version');
    Directory('${dir.path}/typst/tylog').createSync(recursive: true);
    File('${dir.path}/typst/tylog/lib.typ').writeAsStringSync('// $version');
    return dir;
  }

  test('copies the bundled CLI once per version', () {
    final bin = '${tmp.path}/System/bin';
    final source = bundle('1.0.0');
    expect(syncBundledCli(bundled: source.path, bin: bin), CliSync.installed);
    expect(File('$bin/anthorum').readAsStringSync(), 'v1.0.0');
    expect(File('$bin/typst/tylog/lib.typ').existsSync(), isTrue);
    expect(syncBundledCli(bundled: source.path, bin: bin), CliSync.upToDate);

    source.deleteSync(recursive: true);
    final next = bundle('1.1.0');
    expect(syncBundledCli(bundled: next.path, bin: bin), CliSync.installed);
    expect(File('$bin/anthorum').readAsStringSync(), 'v1.1.0');
    expect(Directory('$bin.new').existsSync(), isFalse);
    expect(Directory('$bin.old').existsSync(), isFalse);
  });

  test('the old tool comes back when the new one can not take its place '
      '(21.16)', () {
    final bin = '${tmp.path}/System/bin';
    syncBundledCli(bundled: bundle('1.0.0').path, bin: bin);
    final next = bundle('1.1.0');
    expect(
      IOOverrides.runWithIOOverrides(
        () => syncBundledCli(bundled: next.path, bin: bin),
        _LockedNew('$bin.new'),
      ),
      CliSync.failed,
    );
    expect(File('$bin/anthorum').readAsStringSync(), 'v1.0.0');
  });

  test('a bundle without VERSION is not installed', () {
    final dir = Directory('${tmp.path}/empty')..createSync();
    expect(
      syncBundledCli(bundled: dir.path, bin: '${tmp.path}/bin'),
      CliSync.failed,
    );
    expect(Directory('${tmp.path}/bin').existsSync(), isFalse);
  });

  test('the version is the one of the app it came with', () {
    final dir = bundle('1.2.3+4+abc');
    expect(cliVersion(executable: '${dir.path}/anthorum'), '1.2.3+4+abc');
    expect(cliVersion(executable: '${tmp.path}/dart'), 'development');
  });

  test('links the command, replaces a separate copy after a backup', () {
    final link = '${tmp.path}/home/.local/bin/anthorum';
    final backup = '${tmp.path}/System/bin-replaced';
    CliPath linkCli({required String target, required String link}) =>
        core.linkCli(target: target, link: link, backup: backup);
    expect(linkCli(target: '/a/anthorum', link: link), CliPath.added);
    expect(Link(link).targetSync(), '/a/anthorum');
    expect(linkCli(target: '/a/anthorum', link: link), CliPath.already);
    expect(linkCli(target: '/b/anthorum', link: link), CliPath.added);
    expect(Link(link).targetSync(), '/b/anthorum');

    Link(link).deleteSync();
    File(link).writeAsStringSync('old copy');
    // Never a link to nothing in place of a tool that works.
    expect(linkCli(target: '/a/anthorum', link: link), CliPath.skipped);
    expect(File(link).readAsStringSync(), 'old copy');
    final target = '${bundle('2.0.0').path}/anthorum';
    expect(linkCli(target: target, link: link), CliPath.replaced);
    expect(Link(link).targetSync(), target);
    expect(File('$backup/anthorum').readAsStringSync(), 'old copy');
    expect(linkCli(target: target, link: link), CliPath.already);
  });

  test('finds the bundle beside the app', () {
    final app = '${tmp.path}/Anthorum.app/Contents';
    Directory('$app/MacOS').createSync(recursive: true);
    Directory('$app/Resources/cli').createSync(recursive: true);
    File('$app/Resources/cli/VERSION').writeAsStringSync('1');
    expect(
      bundledCliDir(executable: '$app/MacOS/Anthorum', os: 'macos'),
      '$app/Resources/cli',
    );
    final linux = '${tmp.path}/bundle-linux';
    Directory('$linux/cli').createSync(recursive: true);
    expect(bundledCliDir(executable: '$linux/anthorum', os: 'linux'), isNull);
    File('$linux/cli/VERSION').writeAsStringSync('1');
    expect(
      bundledCliDir(executable: '$linux/anthorum', os: 'linux'),
      '$linux/cli',
    );
  });

  test('Linux thumbnailer entry runs the engine from System/bin', () {
    final data = '${tmp.path}/share';
    expect(
      installLinuxThumbnailer(bin: '/A/System/bin', dataHome: data),
      isTrue,
    );
    final entry = File(
      '$data/thumbnailers/anthorum.thumbnailer',
    ).readAsStringSync();
    expect(
      entry,
      contains(
        'Exec="/A/System/bin/anthorum-engine" thumbnail %i %o --size %s',
      ),
    );
    expect(entry, contains('MimeType=text/x-typst;'));
    expect(
      File('$data/mime/packages/org.anthorum.typst.xml').readAsStringSync(),
      contains('<glob pattern="*.typ"/>'),
    );
    expect(
      installLinuxThumbnailer(bin: '/A/System/bin', dataHome: data),
      isFalse,
    );
  });
}
