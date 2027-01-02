import 'dart:io';

import 'package:anthorum/screenshots_ocr.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/temp_dir.dart';

void main() {
  test(
    'plist records StandardOutPath/StandardErrorPath with the label log',
    () {
      final plist = screenshotLaunchAgentPlist(
        home: '/home/runner',
        vault: '/vault',
        mode: 'watch',
        label: 'org.anthorum.screenshots',
      );
      expect(
        plist,
        contains(
          '<key>StandardOutPath</key>'
          '<string>/home/runner/Nextcloud/InstantUpload/Screenshots/'
          'org.anthorum.screenshots.log</string>',
        ),
      );
      expect(
        plist,
        contains(
          '<key>StandardErrorPath</key>'
          '<string>/home/runner/Nextcloud/InstantUpload/Screenshots/'
          'org.anthorum.screenshots.log</string>',
        ),
      );
    },
  );

  Directory homeDir(String name) => Directory(
    '${Directory.systemTemp.path}/screenshots-ocr-$name-'
    '${DateTime.now().microsecondsSinceEpoch}',
  );

  Future<void> writeAgent(Directory home, String name, String content) async {
    final dir = Directory('${home.path}/Library/LaunchAgents');
    await dir.create(recursive: true);
    await File('${dir.path}/$name').writeAsString(content);
  }

  test('installedScreenshotMode reports off when no agents exist', () async {
    final home = await homeDir('off').create(recursive: true);
    addTearDown(() => deleteTempDir(home));
    expect(await installedScreenshotMode(home: home.path), 'off');
  });

  test(
    'installedScreenshotMode reports watch for a lone ollama agent',
    () async {
      final home = await homeDir('watch').create(recursive: true);
      addTearDown(() => deleteTempDir(home));
      await writeAgent(
        home,
        'org.anthorum.screenshots.plist',
        'ollama_ocr.py --watch',
      );
      expect(await installedScreenshotMode(home: home.path), 'watch');
    },
  );

  test(
    'installedScreenshotMode reports both when agents are present',
    () async {
      final home = await homeDir('both').create(recursive: true);
      addTearDown(() => deleteTempDir(home));
      await writeAgent(
        home,
        'org.anthorum.screenshots.plist',
        'ollama_ocr.py --watch',
      );
      await writeAgent(
        home,
        'org.anthorum.screenshots.schedule.plist',
        'backfill.py',
      );
      expect(await installedScreenshotMode(home: home.path), 'both');
    },
  );

  test('screenshotHealthLine reports current, behind, and invalid health', () {
    expect(
      screenshotHealthLine({'checked_at': '12:34', 'ok': true}),
      'Screenshots up to date (checked 12:34)',
    );
    expect(
      screenshotHealthLine({
        'checked_at': '12:34',
        'ok': false,
        'lag_hours': 2.6,
        'newest_upload': '2026-10-20',
      }),
      'Screenshots behind by 3 h, newest upload 2026-10-20',
    );
    expect(screenshotHealthLine(null), isNull);
  });

  test('a job that skips for hours says since when and why', () {
    final now = DateTime(2027, 1, 2, 15);
    String? line(Object? since, [Object? why]) => screenshotsSkippedLine({
      'last_run': '2027-01-01T01:50:00Z',
      'skipped_since': ?since,
      'skipped_why': ?why,
    }, now: now);
    String ago(Duration time) => now.subtract(time).toUtc().toIso8601String();

    expect(
      line(ago(const Duration(hours: 3)), 'Another run has not ended.'),
      'New screenshots have not been read since today 12:00. '
      'Another run has not ended.',
    );
    expect(
      line(ago(const Duration(hours: 3)), 7),
      'New screenshots have not been read since today 12:00.',
    );
    // One long run is no fault.
    expect(line(ago(const Duration(minutes: 90)), 'Busy.'), isNull);
    expect(line(null), isNull);
    expect(line('soon'), isNull);
    expect(screenshotsSkippedLine(null), isNull);
  });

  test('plist uses the chosen scripts folder and uv path', () {
    final plist = screenshotLaunchAgentPlist(
      home: '/Users/u',
      vault: '/v',
      mode: 'watch',
      scriptsDir: '/x/Shots',
      uvPath: '/u/bin/uv',
    );
    expect(plist, contains('<string>/x/Shots</string>'));
    expect(plist, contains('/x/Shots/org.anthorum.screenshots.log'));
    expect(plist, contains('<string>/u/bin/uv</string>'));
    expect(plist, isNot(contains('Nextcloud')));
  });

  test('findUv finds uv under the home folder', () async {
    final home = await Directory.systemTemp.createTemp('uv-home-');
    addTearDown(() => deleteTempDir(home));
    await File('${home.path}/.local/bin/uv').create(recursive: true);
    expect(
      await findUv(home: home.path, system: const []),
      '${home.path}/.local/bin/uv',
    );
    expect(await findUv(home: '/nonexistent', system: const []), isNull);
  });

  test('missing scripts folder gives a health line, not an error', () async {
    final dir = await Directory.systemTemp.createTemp('shots-');
    addTearDown(() => deleteTempDir(dir));
    expect(
      screenshotScriptsHealth(dir.path),
      'Screenshot scripts not found in ${dir.path}',
    );
    await File('${dir.path}/ollama_ocr.py').create();
    expect(screenshotScriptsHealth(dir.path), isNull);
  });

  test('the Mac applies the wanted screenshot mode only when it differs', () {
    expect(screenshotsNeedApply('watch', '03:00', 'off', '03:00'), isTrue);
    expect(
      screenshotsNeedApply('schedule', '04:00', 'schedule', '03:00'),
      isTrue,
    );
    expect(screenshotsNeedApply('watch', '03:00', 'watch', '03:00'), isFalse);
    // Nothing wanted yet (older vaults): keep what the Mac has.
    expect(screenshotsNeedApply(null, null, 'both', '03:00'), isFalse);
    expect(screenshotsNeedApply('bogus', '03:00', 'off', '03:00'), isFalse);
  });

  test('a Mac publishes the mode it runs when none is wanted yet', () {
    expect(screenshotsToPublish(null, 'both', '03:00'), ('both', '03:00'));
    expect(screenshotsToPublish('watch', 'both', '03:00'), isNull);
    expect(screenshotsToPublish(null, 'nonsense', '03:00'), isNull);
  });

  test(
    'agents survive launchctl reporting error 5 or a slow bootout',
    () async {
      final home = await Directory.systemTemp.createTemp('agents-home-');
      addTearDown(() => deleteTempDir(home));
      await File('${home.path}/.local/bin/uv').create(recursive: true);
      final calls = <String>[];
      var printsUntilLoaded = 2;
      Future<ProcessResult> run(String exe, List<String> args) async {
        calls.add('${exe.split('/').last} ${args.first}');
        if (exe.endsWith('id')) return ProcessResult(0, 0, '501', '');
        if (args.first == 'bootstrap') {
          // Error 5, as launchctl reports while the agent still loads.
          return ProcessResult(0, 5, '', 'Bootstrap failed: 5');
        }
        if (args.first == 'print') {
          return ProcessResult(0, printsUntilLoaded-- > 0 ? 113 : 0, '', '');
        }
        return ProcessResult(0, 0, '', '');
      }

      await configureScreenshotsOcr(
        '/vault',
        'both',
        '03:00',
        home: home.path,
        run: run,
        retryDelay: Duration.zero,
      );
      for (final label in [
        'org.anthorum.screenshots',
        'org.anthorum.screenshots.schedule',
      ]) {
        expect(
          File('${home.path}/Library/LaunchAgents/$label.plist').existsSync(),
          isTrue,
          reason: label,
        );
      }
      expect(
        calls.where((c) => c == 'launchctl bootstrap').length,
        greaterThan(2),
      );
    },
    skip: Platform.isMacOS ? false : 'LaunchAgents exist only on macOS',
  );

  test('a job set up by hand is named without the folder of the account', () {
    return expectLater(
      () async {
        final home = await homeDir('by-hand').create(recursive: true);
        addTearDown(() => deleteTempDir(home));
        await File('${home.path}/.local/bin/uv').create(recursive: true);
        await writeAgent(home, 'org.anthorum.screenshots.plist', 'my own job');
        try {
          await configureScreenshotsOcr(
            '/vault',
            'watch',
            '03:00',
            home: home.path,
            run: (_, _) async => throw StateError('nothing may run'),
            isMac: true,
          );
        } catch (error) {
          return errorText(error, doing: 'change when screenshots are read');
        }
        return '';
      }(),
      completion(
        'Could not change when screenshots are read. A job set up by hand '
        'reads them on this Mac. Move the org.anthorum.screenshots file out of '
        'Library/LaunchAgents in your home folder, then try again.',
      ),
    );
  });

  test('a test run leaves the jobs of this computer alone', () async {
    final ran = <String>[];
    await configureScreenshotsOcr(
      '/vault',
      'off',
      '03:00',
      run: (exe, _) async {
        ran.add(exe);
        throw StateError('a job of this computer was touched');
      },
      isMac: true,
    );
    expect(ran, isEmpty);
  });
}
