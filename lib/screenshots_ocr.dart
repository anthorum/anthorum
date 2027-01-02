import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/date_format.dart' show shortStamp;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_ui/error_text.dart' show SetUpByHand;
import 'package:anthorum_ui/vault_storage.dart' show userHome;

String screenshotLaunchAgentPlist({
  required String home,
  required String vault,
  required String mode,
  String? scriptsDir,
  String? uvPath,
  String time = '03:00',
  String label = 'org.anthorum.screenshots',
}) {
  String xml(String text) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(text);
  final parts = time.split(':');
  final hour = int.tryParse(parts.first) ?? -1;
  final minute = parts.length == 2 ? int.tryParse(parts.last) ?? -1 : -1;
  if (!['watch', 'schedule'].contains(mode) ||
      hour < 0 ||
      hour > 23 ||
      minute < 0 ||
      minute > 59) {
    throw ArgumentError('Invalid screenshot mode or schedule');
  }
  final folder = scriptsDir ?? defaultScreenshotsFolder(home);
  final args = [
    uvPath ?? '/opt/homebrew/bin/uv',
    'run',
    '--directory',
    folder,
    'python',
    if (mode == 'watch') ...[
      'ollama_ocr.py',
      '--watch',
    ] else ...[
      'backfill.py',
      '--vault',
      vault,
    ],
  ];
  return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>${xml(label)}</string>
<key>StandardOutPath</key><string>${xml('$folder/$label.log')}</string>
<key>StandardErrorPath</key><string>${xml('$folder/$label.log')}</string>
<key>EnvironmentVariables</key><dict><key>VAULT_ROOT</key><string>${xml(vault)}</string></dict>
<key>ProgramArguments</key><array>${args.map((a) => '<string>${xml(a)}</string>').join()}</array>
${mode == 'watch' ? '<key>KeepAlive</key><true/><key>RunAtLoad</key><true/>' : '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>$hour</integer><key>Minute</key><integer>$minute</integer></dict>'}
</dict></plist>''';
}

/// What a Mac writes to the synced ai.json when no mode is wanted there yet:
/// the mode it runs, so phones show the truth instead of 'off'.
(String, String)? screenshotsToPublish(
  String? wantedMode,
  String installedMode,
  String time,
) =>
    wantedMode == null &&
        const {'off', 'watch', 'schedule', 'both'}.contains(installedMode)
    ? (installedMode, time)
    : null;

/// Whether the Mac must reinstall its agents: a valid wanted mode/time
/// (from the synced ai.json) that differs from what it applied last.
bool screenshotsNeedApply(
  String? wantedMode,
  String? wantedTime,
  String appliedMode,
  String appliedTime,
) {
  if (wantedMode == null ||
      !const {'off', 'watch', 'schedule', 'both'}.contains(wantedMode)) {
    return false;
  }
  final time = wantedTime ?? appliedTime;
  return wantedMode != appliedMode || time != appliedTime;
}

/// Where the screenshot scripts live when the user has not picked a folder.
String defaultScreenshotsFolder(String home) =>
    '$home/Nextcloud/InstantUpload/Screenshots';

/// First uv binary found: Homebrew, /usr/local, then the user's own installs
/// (`uv.exe` on Windows). LaunchAgents get no login PATH, so the plist needs
/// the absolute path.
Future<String?> findUv({
  String? home,
  List<String> system = const ['/opt/homebrew/bin/uv', '/usr/local/bin/uv'],
}) async {
  final windows = Platform.isWindows;
  final dir =
      home ??
      (windows ? Platform.environment['USERPROFILE'] : null) ??
      userHome();
  final name = windows ? 'uv.exe' : 'uv';
  for (final path in [
    if (!windows) ...system,
    if (dir != null) '$dir/.local/bin/$name',
    if (dir != null) '$dir/.cargo/bin/$name',
  ]) {
    if (await File(path).exists()) return path;
  }
  return null;
}

/// Null when the folder holds the scripts, else a line for the settings status.
String? screenshotScriptsHealth(String folder) =>
    File('$folder/ollama_ocr.py').existsSync()
    ? null
    : 'Screenshot scripts not found in $folder';

/// Inspects which LaunchAgents are installed to report the active screenshot
/// OCR mode. A job that was set up by hand is never one of the app's, also
/// beside one that is. Returns 'both' if both agents exist, 'watch' if only the watch
/// agent exists and runs ollama OCR, 'schedule' if only the watch agent exists
/// and runs backfill (or only the schedule agent exists), 'other' when the
/// job was set up by hand (tool/screenshots_launchd), else 'off'.
Future<String> installedScreenshotMode({String? home}) async {
  final homeDir = home ?? userHome()!;
  final watch = File(
    '$homeDir/Library/LaunchAgents/org.anthorum.screenshots.plist',
  );
  final schedule = File(
    '$homeDir/Library/LaunchAgents/org.anthorum.screenshots.schedule.plist',
  );
  final watchExists = await watch.exists();
  final scheduleExists = await schedule.exists();
  for (final file in [if (watchExists) watch, if (scheduleExists) schedule]) {
    if (!_isAppAgent(await file.readAsString())) return 'other';
  }
  if (watchExists && scheduleExists) return 'both';
  if (watchExists) {
    final content = await watch.readAsString();
    return content.contains('ollama_ocr.py') ? 'watch' : 'schedule';
  }
  return scheduleExists ? 'schedule' : 'off';
}

/// The app's own agents start one of the two scripts themselves.
bool _isAppAgent(String plist) =>
    plist.contains('ollama_ocr.py') || plist.contains('backfill.py');

/// Whether an agent of the app was installed before it named the vault, so
/// its scripts may read another vault's settings.
Future<bool> screenshotAgentsOutdated({String? home}) async {
  final dir = '${home ?? userHome()!}/Library/LaunchAgents';
  for (final name in [
    'org.anthorum.screenshots',
    'org.anthorum.screenshots.schedule',
  ]) {
    final file = File('$dir/$name.plist');
    if (!await file.exists()) continue;
    final plist = await file.readAsString();
    if (_isAppAgent(plist) && !plist.contains('VAULT_ROOT')) return true;
  }
  return false;
}

String? screenshotHealthLine(Map<String, dynamic>? json) {
  if (json == null || json['checked_at'] is! String) return null;
  final checkedAt = json['checked_at'] as String;
  if (checkedAt.isEmpty || json['ok'] is! bool) return null;
  if (json['ok'] == true) {
    return 'Screenshots up to date (checked $checkedAt)';
  }
  final lagHours = json['lag_hours'];
  final newestUpload = json['newest_upload'];
  if (lagHours is! num || newestUpload is! String || newestUpload.isEmpty) {
    return null;
  }
  return 'Screenshots behind by ${lagHours.round()} h, newest upload $newestUpload';
}

/// off | watch (on the fly) | schedule (daily) | both (one agent each).
Future<void> configureScreenshotsOcr(
  String vault,
  String mode,
  String time, {
  String? scriptsDir,
  String? home,
  Future<ProcessResult> Function(String executable, List<String> args)? run,
  Duration retryDelay = const Duration(seconds: 1),
  bool? isMac,
}) async {
  if (!(isMac ?? Platform.isMacOS)) return;
  // A test never changes the jobs of the computer it runs on.
  if (home == null && Platform.environment.containsKey('FLUTTER_TEST')) return;
  final exec = run ?? Process.run;
  if (!['off', 'watch', 'schedule', 'both'].contains(mode)) {
    throw ArgumentError('Invalid screenshot mode');
  }
  final homeDir = home ?? userHome()!;
  final folder = scriptsDir ?? defaultScreenshotsFolder(homeDir);
  final uv = await findUv(home: homeDir);
  if (uv == null) throw StateError('uv not found on PATH');
  const watchLabel = 'org.anthorum.screenshots';
  const scheduleLabel = 'org.anthorum.screenshots.schedule';
  // (label, agent mode). A lone schedule keeps the original label.
  final agents = [
    if (mode == 'watch' || mode == 'both') (watchLabel, 'watch'),
    if (mode == 'schedule') (watchLabel, 'schedule'),
    if (mode == 'both') (scheduleLabel, 'schedule'),
  ];
  // Build every plist first: a bad time must not leave agents half removed.
  final plists = [
    for (final (label, agentMode) in agents)
      (
        label,
        screenshotLaunchAgentPlist(
          home: homeDir,
          vault: vault,
          mode: agentMode,
          time: time,
          label: label,
          scriptsDir: folder,
          uvPath: uv,
        ),
      ),
  ];
  if (await installedScreenshotMode(home: homeDir) == 'other') {
    throw const SetUpByHand(
      'A job set up by hand reads them on this Mac. Move the '
      'org.anthorum.screenshots file out of Library/LaunchAgents in your home '
      'folder, then try again.',
    );
  }
  final uid = (await exec('/usr/bin/id', ['-u'])).stdout.toString().trim();
  final domain = 'gui/$uid';
  File fileFor(String label) =>
      File('$homeDir/Library/LaunchAgents/$label.plist');
  for (final label in [watchLabel, scheduleLabel]) {
    await exec('/bin/launchctl', ['bootout', '$domain/$label']);
    if (await fileFor(label).exists()) await fileFor(label).delete();
  }
  // Every file is written before any load, so a failed load can't lose an
  // agent (a failure here used to leave the schedule agent deleted).
  for (final (label, plist) in plists) {
    final file = fileFor(label);
    await file.parent.create(recursive: true);
    await writeFileAtomic(file, utf8.encode(plist));
  }
  for (final (label, _) in plists) {
    for (var attempt = 0; ; attempt++) {
      final result = await exec('/bin/launchctl', [
        'bootstrap',
        domain,
        fileFor(label).path,
      ]);
      if (result.exitCode == 0) break;
      // launchctl reports error 5 both when the agent loads anyway and while
      // a just-booted-out instance is still exiting: check, then retry.
      final loaded = await exec('/bin/launchctl', ['print', '$domain/$label']);
      if (loaded.exitCode == 0) break;
      if (attempt >= 5) throw StateError('launchctl: ${result.stderr}');
      await Future<void>.delayed(retryDelay);
    }
  }
}

/// Runs in the background with uv, the scripts' folder and the vault as its
/// arguments, and writes to the log of the agents.
const screenshotsBackfillCommand =
    'VAULT_ROOT="\$3" nohup "\$1" run --directory "\$2" python backfill.py '
    '--vault "\$3" >>"\$2/org.anthorum.screenshots.log" 2>&1 </dev/null &';

Future<void> runScreenshotsBackfill(String vault, {String? scriptsDir}) async {
  final home = userHome()!;
  final uv = await findUv();
  if (uv == null) throw StateError('uv not found on PATH');
  // A detached wrapper lets Process.run return immediately while backfill runs.
  final result = await Process.run('/bin/sh', [
    '-c',
    screenshotsBackfillCommand,
    'anthorum-screenshots',
    uv,
    scriptsDir ?? defaultScreenshotsFolder(home),
    vault,
  ]);
  if (result.exitCode != 0) {
    throw StateError('Could not start screenshot processing');
  }
}

/// Skipped runs shorter than this are normal: a long run is still going.
const _skippedTooLong = Duration(hours: 2);

/// Why the reading job has left new screenshots alone for hours, from its
/// status file, or null while it reads. The job writes `skipped_since` at the
/// first run in a row that it skips, and takes it out when it reads again.
String? screenshotsSkippedLine(Map<String, dynamic>? status, {DateTime? now}) {
  final raw = status?['skipped_since'];
  final since = raw is String ? DateTime.tryParse(raw) : null;
  if (since == null) return null;
  final at = now ?? DateTime.now();
  if (at.difference(since) < _skippedTooLong) return null;
  final why = status!['skipped_why'];
  return [
    'New screenshots have not been read since '
        '${shortStamp('$raw', now: at)}.',
    if (why is String && why.trim().isNotEmpty) why.trim(),
  ].join(' ');
}

String screenshotStatusLine(Map<String, dynamic> status) =>
    'Last run: ${status['last_run'] == null ? 'never' : shortStamp('${status['last_run']}')} · '
    '${status['processed'] ?? 0} processed · '
    '${status['skipped_sensitive'] ?? 0} sensitive · '
    '${status['duplicates'] ?? 0} duplicates · '
    '${status['errors'] ?? 0} errors · ${status['pending'] ?? 0} pending';

Future<void> requestScreenshotsRun(
  VaultStorage storage, {
  DateTime? now,
}) async {
  await storage.createDirectory('_system/screenshots');
  await storage.writeText(
    '_system/screenshots/run-request.json',
    jsonEncode({
      'requested_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
    }),
  );
}
