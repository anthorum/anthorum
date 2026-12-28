import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('one Anthorum folder per computer, machine files beside the OS', () {
    final mac = AppPaths.resolve(
      environment: {'HOME': '/Users/a'},
      os: 'macos',
    )!;
    expect(mac.anthorum, '/Users/a/Documents/Anthorum');
    expect(mac.support, '/Users/a/Documents/Anthorum/System');
    expect(mac.logs, '/Users/a/Documents/Anthorum/System/logs');
    expect(mac.firstVault, '/Users/a/Documents/Anthorum/Vault');
    expect(
      mac.keys,
      '/Users/a/Library/Application Support/org.anthorum.app/keys.json',
    );

    final win = AppPaths.resolve(
      environment: {
        'USERPROFILE': r'C:\Users\a',
        'LOCALAPPDATA': r'C:\Users\a\AppData\Local',
      },
      os: 'windows',
    )!;
    expect(win.support, r'C:\Users\a\Documents\Anthorum\System');
    expect(win.backups, r'C:\Users\a\Documents\Anthorum\System\backups');
    expect(win.keys, r'C:\Users\a\AppData\Local\Anthorum\keys.json');

    final chosen = AppPaths.resolve(
      environment: {'HOME': '/home/a'},
      os: 'linux',
      pointer: () => '/data/Anthorum',
    )!;
    expect(chosen.support, '/data/Anthorum/System');
    expect(chosen.machine, '/home/a/.local/share/org.anthorum.app');

    expect(AppPaths.resolve(environment: {}, os: 'linux'), isNull);
    expect(
      AppPaths.resolve(
        environment: {'HOME': '/h', 'ANTHORUM_APP_DIR': '/x'},
        os: 'linux',
      )!.support,
      '/x',
    );
    expect(
      AppPaths.resolve(
        environment: {'HOME': '/h', 'ANTHORUM_HOME': '/y'},
        os: 'linux',
      )!.support,
      '/y/System',
    );
  });

  test('app state moves from the OS folder into System, keys stay', () async {
    final home = await Directory.systemTemp.createTemp('previous-');
    addTearDown(() => home.delete(recursive: true));
    final paths = AppPaths.resolve(
      environment: {'HOME': home.path},
      os: 'linux',
    )!;
    File('${paths.machine}/anthorum_v1.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('db');
    File('${paths.machine}/keys.json').writeAsStringSync('{}');
    File('${paths.machine}/secrets.json').writeAsStringSync('{}');
    final job = File('${paths.machine}/jobs/roadmap-sync/checkout/sync.py')
      ..createSync(recursive: true)
      ..writeAsStringSync('job');
    final appVault = '${paths.machine}/vaults/My-1';
    Directory(appVault).createSync(recursive: true);
    final documents = Directory('${home.path}/Documents')..createSync();
    File('${documents.path}/vaults.json').writeAsStringSync(
      jsonEncode({
        'vaults': [
          {'path': appVault},
          {'path': '/elsewhere/TyLogVault'},
        ],
      }),
    );

    adoptPreviousSupport(paths, documents: documents.path);

    expect(File('${paths.support}/anthorum_v1.db').readAsStringSync(), 'db');
    expect(File(paths.keys).existsSync(), isTrue);
    expect(File('${paths.machine}/secrets.json').existsSync(), isTrue);
    expect(job.existsSync(), isTrue);
    expect(File('${documents.path}/vaults.json').existsSync(), isFalse);
    final registry =
        jsonDecode(File('${paths.support}/vaults.json').readAsStringSync())
            as Map;
    expect(
      [for (final v in registry['vaults'] as List) (v as Map)['path']],
      ['${paths.support}/vaults/My-1', '/elsewhere/TyLogVault'],
    );
    expect(Directory('${paths.support}/vaults/My-1').existsSync(), isTrue);
  });

  test('an early empty database steps aside for the old one', () async {
    final home = await Directory.systemTemp.createTemp('early-db-');
    addTearDown(() => home.delete(recursive: true));
    final paths = AppPaths.resolve(
      environment: {'HOME': home.path},
      os: 'linux',
    )!;
    // 0.43.0 opened tylog.db in System before the first-start choice.
    File('${paths.support}/tylog.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('new');
    File('${paths.support}/tylog.db-wal').writeAsStringSync('w');
    File('${paths.support}/logs/screenshots-pull.log')
      ..createSync(recursive: true)
      ..writeAsStringSync('pass');
    expect(homeFolderInUse(paths.support), isFalse);
    File('${paths.support}/logs/app.log').writeAsStringSync('x');
    expect(homeFolderInUse(paths.support), isTrue);
    File('${paths.support}/logs/app.log').deleteSync();
    File('${paths.machine}/tylog.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('the old index and revisions');

    final report = adoptPreviousSupport(paths);

    expect(
      File('${paths.support}/tylog.db').readAsStringSync(),
      'the old index and revisions',
    );
    expect(File('${paths.support}/tylog.db-wal').existsSync(), isFalse);
    final aside = Directory(paths.support)
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .where((name) => name.startsWith('tylog-early-'))
        .toList();
    expect(aside, hasLength(2));
    expect(report, contains(startsWith('set aside')));
    expect(homeFolderInUse(paths.support), isTrue);
  });

  test('a database in use is never set aside for a smaller old one', () async {
    final home = await Directory.systemTemp.createTemp('early-db-');
    addTearDown(() => home.delete(recursive: true));
    final paths = AppPaths.resolve(
      environment: {'HOME': home.path},
      os: 'linux',
    )!;
    File('${paths.support}/tylog.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('a big database in use');
    File('${paths.machine}/tylog.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');

    final report = adoptPreviousSupport(paths);

    expect(
      File('${paths.support}/tylog.db').readAsStringSync(),
      'a big database in use',
    );
    expect(report, contains(startsWith('kept')));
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
