import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('platform folders follow each OS convention', () {
    final mac = AppPaths.resolve(
      environment: {'HOME': '/Users/a'},
      os: 'macos',
    )!;
    expect(
      mac.support,
      '/Users/a/Library/Application Support/org.anthorum.app',
    );
    expect(mac.cache, '/Users/a/Library/Caches/org.anthorum.app');
    expect(mac.logs, '/Users/a/Library/Logs/Anthorum');
    expect(mac.keys, '${mac.support}/keys.json');

    final win = AppPaths.resolve(
      environment: {
        'USERPROFILE': r'C:\Users\a',
        'APPDATA': r'C:\Users\a\AppData\Roaming',
        'LOCALAPPDATA': r'C:\Users\a\AppData\Local',
      },
      os: 'windows',
    )!;
    expect(win.support, r'C:\Users\a\AppData\Roaming\org.anthorum\Anthorum');
    expect(win.logs, r'C:\Users\a\AppData\Local\Anthorum\logs');
    expect(win.backups, '${win.support}\\backups');

    final linux = AppPaths.resolve(
      environment: {'HOME': '/home/a', 'XDG_STATE_HOME': '/state'},
      os: 'linux',
    )!;
    expect(linux.support, '/home/a/.local/share/org.anthorum.app');
    expect(linux.cache, '/home/a/.cache/anthorum');
    expect(linux.logs, '/state/anthorum');

    expect(AppPaths.resolve(environment: {}, os: 'linux'), isNull);
    expect(
      AppPaths.resolve(
        environment: {'HOME': '/h', 'ANTHORUM_APP_DIR': '/x'},
        os: 'linux',
      )!.support,
      '/x',
    );
  });

  test('old TyLog files move into the app folders, notes never', () async {
    final home = await Directory.systemTemp.createTemp('legacy-home-');
    addTearDown(() => home.delete(recursive: true));
    final paths = AppPaths.resolve(
      environment: {'HOME': home.path},
      os: 'linux',
    )!;
    File('${home.path}/.tylog/keys.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"studio":"k"}');
    File('${home.path}/.tylog/backups/heal-1/notes/a.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('a');
    File('${home.path}/.tylog/gold/x.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    File('${home.path}/.tylog-cluster-state.json').writeAsStringSync('{}');
    File('${home.path}/.tylog-enrich.lock').writeAsStringSync('');
    File('${home.path}/.tylog/lab/run.sh')
      ..createSync(recursive: true)
      ..writeAsStringSync('#');
    // An existing backups folder is merged, not replaced.
    File('${paths.backups}/older/b.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('b');

    final moves = legacyMoves(paths);
    expect(moves.map((m) => m.from), isNot(contains(endsWith('lab'))));
    final report = applyLegacyMoves(moves, paths);
    expect(report.where((line) => line.startsWith('kept')), isEmpty);

    expect(File(paths.keys).readAsStringSync(), '{"studio":"k"}');
    expect(File('${paths.backups}/heal-1/notes/a.typ').existsSync(), isTrue);
    expect(File('${paths.backups}/older/b.typ').existsSync(), isTrue);
    expect(File('${paths.dev}/gold/x.json').existsSync(), isTrue);
    expect(File('${paths.support}/cluster-state.json').existsSync(), isTrue);
    expect(File('${home.path}/.tylog-enrich.lock').existsSync(), isFalse);
    // The lab job still runs from ~/.tylog/lab: left for its installer.
    expect(legacyLeftovers(paths), ['${home.path}/.tylog/lab']);
    expect(legacyMoves(paths), isEmpty);
  });

  test('keys stay while old workers still read them', () async {
    final home = await Directory.systemTemp.createTemp('legacy-home-');
    addTearDown(() => home.delete(recursive: true));
    final paths = AppPaths.resolve(
      environment: {'HOME': home.path},
      os: 'linux',
    )!;
    File('${home.path}/.tylog/keys.json').createSync(recursive: true);
    Directory('${home.path}/.tylog/worker').createSync();
    expect(legacyMoves(paths), isEmpty);
  });

  test('a target that exists is kept and reported', () async {
    final home = await Directory.systemTemp.createTemp('legacy-home-');
    addTearDown(() => home.delete(recursive: true));
    final paths = AppPaths.resolve(
      environment: {'HOME': home.path},
      os: 'linux',
    )!;
    File('${home.path}/.tylog/keys.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    File(paths.keys)
      ..createSync(recursive: true)
      ..writeAsStringSync('new');
    final report = applyLegacyMoves(legacyMoves(paths), paths);
    expect(report.single, startsWith('kept'));
    expect(File(paths.keys).readAsStringSync(), 'new');
    expect(File('${home.path}/.tylog/keys.json').existsSync(), isTrue);
  });
}
