// The walk on an Android phone, over adb.
import 'dart:convert';
import 'dart:io';

import 'results.dart';

/// The app in the front of the phone, from `dumpsys activity activities`.
/// Null when the phone doesn't say.
String? frontApp(String activities) => RegExp(
  r'(?:mResumedActivity|topResumedActivity)[:=]\s*ActivityRecord\{\S+ \S+ ([\w.]+)/',
).firstMatch(activities)?.group(1);

class PhoneRun {
  PhoneRun({
    required this.package,
    required this.activity,
    required this.buildCommand,
    required this.apk,
    this.untouched = const [],
    this.files = const {},
  });

  factory PhoneRun.fromSettings(Map<String, Object?> settings) {
    final phone = settings['phone'] as Map<String, Object?>?;
    if (phone == null) {
      throw const FormatException('button_walk.json has no "phone"');
    }
    return PhoneRun(
      package: phone['package'] as String,
      activity: phone['activity'] as String,
      buildCommand: (phone['build'] as List).cast(),
      apk: phone['apk'] as String,
      untouched: (phone['untouched'] as List? ?? const []).cast(),
      files: (phone['files'] as Map? ?? const {}).cast(),
    );
  }

  /// The test app. Installed over itself, never removed: its data stays.
  final String package;
  final String activity;
  final List<String> buildCommand;
  final String apk;

  /// The real apps: checked before and after.
  final List<String> untouched;

  /// Handed to the test on every run: name on the phone, path here.
  final Map<String, String> files;

  static const _silent = Duration(seconds: 180); // no new line: it hangs
  static const _maxDeaths = 20;

  String get _box => '/sdcard/Android/data/$package/files/button_walk';

  Future<void> build() async {
    final process = await Process.start(
      buildCommand.first,
      buildCommand.skip(1).toList(),
      mode: ProcessStartMode.inheritStdio,
      runInShell: Platform.isWindows,
    );
    if (await process.exitCode != 0) throw StateError('the build failed');
    stdout.writeln(apk);
  }

  Future<void> run(
    String serial,
    Directory out,
    Map<String, Object?> config, {
    Map<String, String> give = const {},
    String? apk,
    String? putBack,
  }) async {
    final app = apk ?? this.apk;
    final handed = {...files, ...give};
    for (final path in [app, ...handed.values, ?putBack]) {
      if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
        throw FileSystemException('not found', path);
      }
    }
    final manifest = await Process.run('unzip', [
      '-p', app, 'AndroidManifest.xml', //
    ], stdoutEncoding: latin1);
    final text = (manifest.stdout as String).replaceAll('\x00', '');
    if (!text.contains(package)) throw StateError('$app is not $package');

    final home = Platform.environment['HOME'];
    final sdk =
        Platform.environment['ANDROID_HOME'] ?? '$home/Library/Android/sdk';
    final own = '$sdk/platform-tools/adb';
    final tool = File(own).existsSync() ? own : 'adb';
    Future<String> adb(List<String> command, {bool check = true}) async {
      final run = await Process.run(
        tool,
        ['-s', serial, ...command],
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(const Duration(minutes: 10));
      if (check && run.exitCode != 0) {
        throw ProcessException('adb', command, '${run.stderr}', run.exitCode);
      }
      return run.stdout as String;
    }

    Future<String?> installed(String name) async =>
        RegExp(r'firstInstallTime=(.*)')
            .firstMatch(
              await adb(['shell', 'dumpsys', 'package', name], check: false),
            )
            ?.group(1)
            ?.trim();

    out.createSync(recursive: true);
    final results = File('${out.path}/results.jsonl');
    if (results.existsSync()) results.deleteSync();
    final shots = Directory('${out.path}/shots');
    if (shots.existsSync()) shots.deleteSync(recursive: true);
    final before = {
      for (final name in [...untouched, package]) name: await installed(name),
    };
    final screen = (await adb([
      'shell', 'settings', 'get', 'system', 'screen_off_timeout', //
    ])).trim();

    Future<void> start({required bool resume}) async {
      final file = File('${out.path}/config.json')
        ..writeAsStringSync(jsonEncode({...config, 'resume': resume}));
      await adb(['push', file.path, '$_box/config.json']);
      // An emulator keeps the shell as owner of what adb puts there, and the
      // app may then neither read nor write it. A phone has no such rights.
      await adb(['shell', 'chmod', '-R', '777', _box], check: false);
      await adb(['shell', 'am', 'force-stop', package]);
      await Future<void>.delayed(const Duration(seconds: 1));
      // Not `monkey -p`: its rotation event switches the phone's rotation
      // lock off.
      await adb([
        'shell', 'am', 'start', '-a', 'android.intent.action.MAIN', //
        '-c', 'android.intent.category.LAUNCHER', '-n', '$package/$activity',
      ]);
    }

    try {
      await adb([
        'shell', 'settings', 'put', 'system', 'screen_off_timeout', //
        '1800000',
      ]);
      await adb(['install', '-r', app]);
      await adb(['shell', 'rm -rf $_box && mkdir -p $_box']);
      for (final MapEntry(key: name, value: path) in handed.entries) {
        await adb(['push', path, '$_box/$name']);
      }
      await start(resume: false);
      var lines = -1;
      var changed = DateTime.now();
      var died = 0;
      while (true) {
        await Future<void>.delayed(const Duration(seconds: 5));
        await adb([
          'pull', '$_box/results.jsonl', results.path, //
        ], check: false);
        final events = readEvents(results);
        final last = events.lastOrNull;
        if (last?['event'] == 'report' &&
            (last!['broken'] != true || openPages(events).isEmpty)) {
          break;
        }
        if (events.length != lines) {
          lines = events.length;
          changed = DateTime.now();
        }
        final alive = (await adb([
          'shell', 'pidof', package, //
        ], check: false)).trim().isNotEmpty;
        final front = frontApp(
          await adb([
            'shell', 'dumpsys', 'activity', 'activities', //
          ], check: false),
        );
        if (alive && lines > 0 && front != null && front != package) {
          stdout.writeln(
            'STOPPED: $front is in front, not the test app: a press left the '
            'app, or somebody uses the phone',
          );
          break;
        }
        final broken = last?['event'] == 'report';
        if (alive && !broken && DateTime.now().difference(changed) < _silent) {
          continue;
        }
        died++;
        File('${out.path}/logcat-$died.txt').writeAsStringSync(
          await adb(['logcat', '-d', '-t', '3000'], check: false),
        );
        stdout.writeln(
          'the app ${broken
              ? 'broke'
              : alive
              ? 'hangs'
              : 'died'} after $lines lines; '
          'starting it again',
        );
        if (died > _maxDeaths || lines == 0) break;
        await start(resume: true);
        changed = DateTime.now();
      }
    } finally {
      await adb(['shell', 'am', 'force-stop', package], check: false);
      if (config['shots'] == true) {
        await adb(['pull', '$_box/shots', out.path], check: false);
      }
      if (int.tryParse(screen) != null) {
        await adb([
          'shell', 'settings', 'put', 'system', 'screen_off_timeout', //
          screen,
        ], check: false);
      }
      if (putBack != null) await adb(['install', '-r', putBack]);
    }
    File('${out.path}/logcat.txt').writeAsStringSync(
      await adb([
        'logcat', '-d', '-t', '20000', '-s', 'flutter', //
      ], check: false),
    );
    for (final MapEntry(key: name, value: time) in before.entries) {
      if (name == package && time == null) continue; // its first install
      if (await installed(name) != time) {
        stdout.writeln('WARNING: $name was installed anew during the run');
      }
    }
  }
}
