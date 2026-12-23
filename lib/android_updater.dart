import 'dart:io';

import 'package:flutter/services.dart';

import 'desktop_updater.dart';
import 'play_build.dart';

/// The package the GitHub release APK installs as. Debug and `.profiletest`
/// builds carry a suffix: the release APK would install beside them as a
/// second app, so they never offer it.
const androidReleasePackage = 'org.anthorum.app';

const _channel = MethodChannel('org.anthorum.app/updater');

/// How often the automatic check may ask GitHub (the manual one always does).
/// A little under a day, so a phone opened at the same time each morning
/// still checks daily.
const autoCheckInterval = Duration(hours: 20);

/// True when an automatic check is due: never checked, a clock set back, or
/// [autoCheckInterval] passed since [lastChecked].
bool updateCheckDue(DateTime? lastChecked, DateTime now) =>
    lastChecked == null ||
    lastChecked.isAfter(now) ||
    now.difference(lastChecked) >= autoCheckInterval;

/// True on an Android build that the release APK updates (not debug or
/// `.profiletest`, and not from Google Play, which updates it).
Future<bool> androidSelfUpdatable() async {
  if (!Platform.isAndroid || playBuild) return false;
  try {
    return await _channel.invokeMethod<String>('packageName') ==
        androidReleasePackage;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Thrown when a downloaded APK is not an update this app should install.
class ApkRejected implements Exception {
  const ApkRejected(this.reason);
  final String reason;
  @override
  String toString() => 'Update refused: $reason';
}

/// What the platform side read from a downloaded APK.
typedef ApkFacts = ({
  String package,
  int versionCode,
  int installedVersionCode,
  bool sameSigner,
});

/// Why [facts] must not be installed, or null when it is a newer build of
/// this package signed by the same key.
String? apkProblem(ApkFacts facts, {String package = androidReleasePackage}) {
  if (facts.package != package) {
    return 'it is ${facts.package}, not $package';
  }
  if (!facts.sameSigner) return 'it is signed by a different key';
  if (facts.versionCode <= facts.installedVersionCode) {
    return 'it is not newer than the installed build';
  }
  return null;
}

/// Downloads the release APK into [directory], checks it against the SHA-256
/// published with the release, then checks its package and signer and hands
/// it to the system installer, which asks the user to confirm.
///
/// Throws [UpdateNotVerified] or [ApkRejected] (the download is deleted), or
/// an [HttpException] when the download fails. Returns once the install
/// prompt is up; Android then replaces and restarts the app.
Future<void> downloadAndInstallApk(
  UpdateInfo info, {
  required Directory directory,
  void Function(double progress)? onProgress,
}) async {
  final apk = File('${directory.path}/anthorum-update.apk');
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final request = await http.getUrl(Uri.parse(info.zipUrl));
    request.headers.set(HttpHeaders.userAgentHeader, 'Anthorum-Updater');
    final response = await request.close();
    if (response.statusCode != 200) {
      throw HttpException(
        'HTTP ${response.statusCode}',
        uri: Uri.parse(info.zipUrl),
      );
    }
    final total = response.contentLength;
    final sink = apk.openWrite();
    var received = 0;
    await for (final chunk in response) {
      received += chunk.length;
      sink.add(chunk);
      if (total > 0) onProgress?.call(received / total);
    }
    await sink.close();
    await verifyDownloadedZip(apk, info, http);
    final raw = await _channel.invokeMapMethod<String, Object?>('check', {
      'path': apk.path,
    });
    if (raw == null) throw const ApkRejected('it could not be read');
    final problem = apkProblem((
      package: raw['package'] as String? ?? '',
      versionCode: (raw['versionCode'] as num?)?.toInt() ?? 0,
      installedVersionCode: (raw['installedVersionCode'] as num?)?.toInt() ?? 0,
      sameSigner: raw['sameSigner'] == true,
    ));
    if (problem != null) throw ApkRejected(problem);
    onProgress?.call(1);
    await _channel.invokeMethod<bool>('install', {'path': apk.path});
    // The installer session holds its own copy now.
    apk.deleteSync();
  } catch (_) {
    if (apk.existsSync()) apk.deleteSync();
    rethrow;
  } finally {
    http.close(force: true);
  }
}

/// Called with the installer's message when an install stops after the
/// prompt (not when the user cancels it).
void onAndroidInstallFailed(void Function(String message) handler) {
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'installFailed') return;
    final args = (call.arguments as Map?) ?? const {};
    // STATUS_FAILURE_ABORTED: the user pressed Cancel on the system prompt.
    if (args['status'] == 3) return;
    handler(args['message'] as String? ?? 'Install failed');
  });
}
