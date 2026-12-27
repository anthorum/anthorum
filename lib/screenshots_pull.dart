import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/http_limits.dart';
import 'nextcloud_sync.dart' show NextcloudConfig;
import 'nextcloud_sync/dav_xml.dart';
import 'screenshots_ocr.dart' show findUv;

/// The phone's instant-upload folder, relative to the user's Nextcloud files.
const screenshotsRemoteFolder = 'InstantUpload/Screenshots';

/// What one pull did.
class ScreenshotsPullResult {
  const ScreenshotsPullResult({required this.downloaded, required this.listed});

  /// Relative paths written this run (new or changed on the server).
  final List<String> downloaded;

  /// Files the server listed.
  final int listed;

  bool get changed => downloaded.isNotEmpty;
}

class _Entry {
  const _Entry(this.path, this.size, this.modified);
  final String path;
  final int? size;
  final DateTime? modified;
}

/// Files the pull mirrors: the pictures, at any depth. Never the scripts and
/// settings that may lie beside them: what a synced folder holds is not run
/// ([screenshotScriptsHash]).
bool screenshotsPullWants(String path) {
  final parts = path.split('/');
  return !path.contains(r'\') &&
      !parts.contains('..') &&
      !parts.last.startsWith('.') &&
      _isImage(path);
}

bool _isImage(String path) => const [
  '.png', '.jpg', '.jpeg', '.webp', '.heic', //
].any(path.toLowerCase().endsWith);

/// Mirrors [screenshotsRemoteFolder] from the vault's Nextcloud account into
/// [local], download only: nothing on the server is changed or deleted, and
/// nothing local is deleted. A file is fetched when it is missing locally or
/// its size or date differs, so a re-run after an interruption resumes. With
/// [imagesSince], older uploads are left on the server: they were processed
/// already (by the Mac), and the PC should not fetch years of history.
///
/// Uses the login Anthorum's vault sync already holds; the folder sits next to
/// the vault (`TyLogVault`) in the same account.
Future<ScreenshotsPullResult> pullScreenshotUploads(
  NextcloudConfig config,
  Directory local, {
  String remoteFolder = screenshotsRemoteFolder,
  HttpClient? client,
  int maxDepth = 3,
  DateTime? imagesSince,
}) async {
  if (config.isWebDav) {
    throw StateError('Screenshot uploads need a Nextcloud account');
  }
  final http = client ?? limitedClient();
  final auth = basicAuth(config.username.trim(), config.password);
  final root = config.filesUri.resolve(
    '${remoteFolder.split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/')}/',
  );
  try {
    final entries = <_Entry>[];
    Future<void> visit(String rel, int depth) async {
      final uri = root.resolve(rel);
      final response = await sendWithin(
        http,
        'PROPFIND',
        uri,
        headers: {
          HttpHeaders.authorizationHeader: auth,
          HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
          'Depth': '1',
        },
        body: propfindBody(const [
          'd:resourcetype',
          'd:getcontentlength',
          'd:getlastmodified',
        ]),
      );
      final body = await textOf(response, uri);
      if (response.statusCode == 404 && rel.isEmpty) return;
      if (response.statusCode != 207) {
        throw HttpException(
          'Listing $remoteFolder failed (${response.statusCode})',
          uri: uri,
        );
      }
      for (final item in parseScreenshotsPropfind(body, root.path)) {
        if (item.path == rel || item.path.isEmpty) continue;
        if (item.isFolder) {
          final name = item.path.split('/').where((s) => s.isNotEmpty).last;
          // Only dated upload folders (2026/12): the Mac keeps outputs,
          // benchmarks and backups (with image copies) beside the uploads.
          if (depth < maxDepth && RegExp(r'^\d+$').hasMatch(name)) {
            await visit(item.path, depth + 1);
          }
        } else if (screenshotsPullWants(item.path) &&
            !(imagesSince != null &&
                _isImage(item.path) &&
                item.modified != null &&
                item.modified!.isBefore(imagesSince))) {
          entries.add(_Entry(item.path, item.size, item.modified));
        }
      }
    }

    await visit('', 0);
    final downloaded = <String>[];
    for (final entry in entries) {
      final file = File(
        [local.path, ...entry.path.split('/')].join(Platform.pathSeparator),
      );
      final known = await _hasUpload(file, entry);
      if (known == true) continue;
      final uri = root.resolve(
        entry.path.split('/').map(Uri.encodeComponent).join('/'),
      );
      final response = await sendWithin(
        http,
        'GET',
        uri,
        headers: {HttpHeaders.authorizationHeader: auth},
      );
      if (response.statusCode != 200) {
        await bodyOf(response, uri).drain<void>();
        throw HttpException(
          'Download ${entry.path} failed (${response.statusCode})',
        );
      }
      await file.parent.create(recursive: true);
      final part = File('${file.path}.part');
      await saveBody(response, uri, part);
      if (entry.size != null && await part.length() != entry.size) {
        await part.delete();
        throw HttpException('Download ${entry.path} was cut short');
      }
      // Without a date only the bytes say whether it is another file.
      if (known == null && await _sameBytes(file, part)) {
        await part.delete();
        continue;
      }
      if (await file.exists()) await file.delete();
      await part.rename(file.path);
      if (entry.modified != null) {
        await file.setLastModified(entry.modified!);
      }
      downloaded.add(entry.path);
    }
    return ScreenshotsPullResult(
      downloaded: downloaded,
      listed: entries.length,
    );
  } finally {
    if (client == null) http.close(force: true);
  }
}

/// Whether [file] is the upload the server lists. Its date is the upload's,
/// set after the download; some file systems keep it to two seconds. Null when
/// the server gives no date (Nextcloud always does): the size alone can't say.
Future<bool?> _hasUpload(File file, _Entry entry) async {
  final stat = await file.stat();
  if (stat.type == FileSystemEntityType.notFound) return false;
  if (entry.size != null && stat.size != entry.size) return false;
  final modified = entry.modified;
  if (modified == null) return null;
  return stat.modified.difference(modified).abs() <= const Duration(seconds: 2);
}

Future<bool> _sameBytes(File a, File b) async =>
    await a.length() == await b.length() &&
    await sha256.bind(a.openRead()).first ==
        await sha256.bind(b.openRead()).first;

/// Whether [target] is the first part of [source]: a copy that was stopped.
Future<bool> _cutShort(File target, File source) async {
  final length = await target.length();
  return length < await source.length() &&
      await sha256.bind(target.openRead()).first ==
          await sha256.bind(source.openRead(0, length)).first;
}

/// One PROPFIND entry, with its path relative to [rootPath] (folders keep a
/// trailing '/').
typedef ScreenshotsDavItem = ({
  String path,
  bool isFolder,
  int? size,
  DateTime? modified,
});

List<ScreenshotsDavItem> parseScreenshotsPropfind(
  String body,
  String rootPath,
) {
  final items = <ScreenshotsDavItem>[];
  final rootDecoded = Uri.decodeComponent(rootPath);
  readDavEntries(body, (entry) {
    final href = entry.href;
    if (href == null) return;
    final path = Uri.decodeComponent(Uri.parse(href).path);
    if (!path.startsWith(rootDecoded)) return;
    final modified = entry.modified;
    items.add((
      path: path.substring(rootDecoded.length),
      isFolder: entry.isCollection,
      size: int.tryParse(entry.length ?? ''),
      modified: modified == null ? null : _parseHttpDate(modified),
    ));
  });
  return items;
}

DateTime? _parseHttpDate(String value) {
  try {
    return HttpDate.parse(value);
  } on FormatException {
    return null;
  } on HttpException {
    return null;
  }
}

/// Whether this device should pull and process screenshots: `ai.json`
/// `tasks.screenshots.host` names it, and the wanted mode is not 'off'.
/// With no host set the Mac keeps the job, as before.
bool screenshotsHostIsHere(String? host, String? mode, String deviceName) =>
    host != null &&
    host.trim().toLowerCase() == deviceName.trim().toLowerCase() &&
    mode != 'off';

/// The cut-off for a first pull: a day before the last processing run that
/// the vault records (`_system/screenshots/status.json`), so uploads the Mac
/// already handled stay on the server. Null (pull everything) when unknown.
DateTime? screenshotsPullSince(Map<String, Object?>? status) {
  final last = status?['last_run'];
  final at = last is String ? DateTime.tryParse(last) : null;
  return at?.subtract(const Duration(days: 1));
}

/// One folder where this device's OS saves screenshots. [namedOnly]: the
/// folder holds other files too (the macOS Desktop), so only files named
/// like a screenshot count.
typedef ScreenshotSource = ({Directory dir, bool namedOnly});

/// Name starts screenshot tools give their files, in the languages in use
/// here: macOS, gnome-screenshot, Spectacle, xfce4-screenshooter (MX Linux).
const _screenshotNamePrefixes = [
  'screenshot',
  'screen shot',
  'снимок экрана',
  'captura de ecrã',
  'captura de tela',
  'captura de pantalla',
  'bildschirmfoto',
];

bool _namedLikeScreenshot(String name) {
  final lower = name.toLowerCase();
  return _screenshotNamePrefixes.any(lower.startsWith) ||
      // Flameshot's default: 2026-12-14_14-30-15.png
      RegExp(r'^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}').hasMatch(lower);
}

/// Where this device's OS saves screenshots, for [os] as
/// `Platform.operatingSystem` names it.
/// - macOS: the folder set in `com.apple.screencapture location`
///   ([macLocation]), else the Desktop.
/// - Windows (Win+PrtScn, Snipping Tool): Pictures/Screenshots, which
///   OneDrive can move under itself.
/// - Linux: Pictures/Screenshots (GNOME, Spectacle), then Pictures and the
///   home folder (xfce4-screenshooter on MX Linux, Flameshot), where only
///   screenshot-named files count. [xdgPictures] is `XDG_PICTURES_DIR` from
///   `~/.config/user-dirs.dirs`, which a localised desktop renames.
///   [xfceDir] is xfce4-screenshooter's `screenshot_dir`, a URI such as
///   `file:///home/c/Pictures` or the invalid `file:~/Pictures` it can
///   write by default; both are read as folders.
List<ScreenshotSource> nativeScreenshotSources(
  String home, {
  required String os,
  String? macLocation,
  String? xdgPictures,
  String? xfceDir,
}) {
  Directory dir(String path) =>
      Directory(path.replaceAll('/', Platform.pathSeparator));
  String expand(String path) {
    var p = path.trim();
    if (p.startsWith('file://')) {
      try {
        p = Uri.parse(p).toFilePath(windows: false);
      } catch (_) {
        p = Uri.decodeFull(p.substring('file://'.length));
      }
    } else if (p.startsWith('file:')) {
      p = p.substring('file:'.length);
    }
    if (p.startsWith('~')) p = '$home${p.substring(1)}';
    if (p.startsWith(r'$HOME')) p = '$home${p.substring(5)}';
    return p;
  }

  switch (os) {
    case 'macos':
      final location = expand(macLocation ?? '');
      return [
        (
          dir: dir(location.isEmpty ? '$home/Desktop' : location),
          namedOnly: true,
        ),
      ];
    case 'linux':
      final pictures = {
        if (xfceDir != null && expand(xfceDir).isNotEmpty) expand(xfceDir),
        if (xdgPictures != null && expand(xdgPictures).isNotEmpty)
          expand(xdgPictures),
        '$home/Pictures',
      };
      return [
        for (final p in pictures)
          (dir: dir('$p/Screenshots'), namedOnly: false),
        for (final p in pictures) (dir: dir(p), namedOnly: true),
        (dir: dir(home), namedOnly: true),
      ];
    default:
      return [
        (dir: dir('$home/Pictures/Screenshots'), namedOnly: false),
        (dir: dir('$home/OneDrive/Pictures/Screenshots'), namedOnly: false),
      ];
  }
}

/// `XDG_PICTURES_DIR` from a `user-dirs.dirs` file's text, if set.
String? xdgPicturesDir(String userDirs) => RegExp(
  r'^XDG_PICTURES_DIR="([^"]*)"',
  multiLine: true,
).firstMatch(userDirs)?.group(1);

/// xfce4-screenshooter's `screenshot_dir` from its rc file's text
/// (`~/.config/xfce4/xfce4-screenshooter`), if set.
String? xfceScreenshotDir(String rc) => RegExp(
  r'^screenshot_dir=(.+)$',
  multiLine: true,
).firstMatch(rc)?.group(1)?.trim();

/// This device's screenshots taken since [since], each with the dated path
/// it gets in the inbox (`2026/12/<name>`, like the phone's uploads).
Future<List<(File, String)>> _newScreenshots(
  List<ScreenshotSource> sources,
  DateTime since,
) async {
  final found = <(File, String)>[];
  for (final source in sources) {
    if (!await source.dir.exists()) continue;
    await for (final entity in source.dir.list(followLinks: false)) {
      if (entity is! File || !_isImage(entity.path)) continue;
      final name = entity.uri.pathSegments.last;
      if (source.namedOnly && !_namedLikeScreenshot(name)) continue;
      final modified = (await entity.lastModified()).toLocal();
      if (modified.isBefore(since)) continue;
      final month = modified.month.toString().padLeft(2, '0');
      found.add((entity, '${modified.year}/$month/$name'));
    }
  }
  return found;
}

/// Sends this device's own new screenshots (from [sources], taken since
/// [since]) into the one screenshots inbox, `InstantUpload/Screenshots`,
/// where the screenshots host pulls and processes them with the phone's.
/// With [config] they go up over the vault's Nextcloud login (Anthorum's own
/// sync); without one, they are copied into [clientFolder], the local copy
/// of the inbox a Nextcloud desktop client uploads. A shot already in the
/// inbox under the same dated name is skipped. Never deletes anything.
/// Returns the inbox paths sent.
Future<List<String>> sendOwnScreenshots({
  NextcloudConfig? config,
  Directory? clientFolder,
  required List<ScreenshotSource> sources,
  required DateTime since,
  String remoteFolder = screenshotsRemoteFolder,
  HttpClient? client,
}) async {
  final pending = await _newScreenshots(sources, since);
  if (pending.isEmpty) return const [];
  if (config == null || config.isWebDav) {
    if (clientFolder == null || !await clientFolder.exists()) {
      return const [];
    }
    final sent = <String>[];
    for (final (file, rel) in pending) {
      final target = File(
        [clientFolder.path, ...rel.split('/')].join(Platform.pathSeparator),
      );
      if (await target.exists() && !await _cutShort(target, file)) continue;
      await target.parent.create(recursive: true);
      // Whole or not at all; the Nextcloud client leaves a .part file alone.
      final part = await file.copy('${target.path}.part');
      await part.rename(target.path);
      sent.add(rel);
    }
    return sent;
  }
  final http = client ?? limitedClient();
  final auth = basicAuth(config.username.trim(), config.password);
  final root = config.filesUri.resolve(
    '${remoteFolder.split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/')}/',
  );
  final present = <String>{};
  Future<int> send(String method, String rel, {File? body}) async {
    final uri = root.resolve(rel);
    Never silent() =>
        throw HttpException('The server stopped answering.', uri: uri);
    final request = await http
        .openUrl(method, uri)
        .timeout(HttpLimits.answer, onTimeout: silent);
    request.headers.set(HttpHeaders.authorizationHeader, auth);
    if (method == 'PROPFIND') {
      request.headers
        ..set('Depth', '1')
        ..contentType = ContentType('application', 'xml', charset: 'utf-8');
      request.write(propfindBody(const ['d:resourcetype']));
    }
    if (body != null) {
      request.headers.contentLength = await body.length();
      await sendBody(request, body.openRead());
    }
    final response = await request.close().timeout(
      HttpLimits.answer,
      onTimeout: silent,
    );
    if (method == 'PROPFIND' && response.statusCode == 207) {
      final text = await textOf(response, uri);
      for (final item in parseScreenshotsPropfind(text, root.path)) {
        if (!item.isFolder) present.add(item.path);
      }
    } else {
      await bodyOf(response, uri).drain<void>();
    }
    return response.statusCode;
  }

  try {
    // What the inbox already holds, one listing per month folder.
    final months = {for (final (_, rel) in pending) rel.substring(0, 8)};
    for (final month in months) {
      await send('PROPFIND', month);
    }
    final made = <String>{};
    Future<void> mkcol(String rel) async {
      if (!made.add(rel)) return;
      final status = await send('MKCOL', rel);
      // 405: it exists already.
      if (status != 201 && status != 405) {
        throw HttpException('Creating $remoteFolder/$rel failed ($status)');
      }
    }

    final sent = <String>[];
    for (final (file, rel) in pending) {
      if (present.contains(rel)) continue;
      final parts = rel.split('/');
      await mkcol('');
      await mkcol('${parts[0]}/');
      await mkcol('${parts[0]}/${parts[1]}/');
      final status = await send(
        'PUT',
        parts.map(Uri.encodeComponent).join('/'),
        body: file,
      );
      if (status != 201 && status != 204) {
        throw HttpException('Upload $rel failed ($status)');
      }
      present.add(rel);
      sent.add(rel);
    }
    return sent;
  } finally {
    if (client == null) http.close(force: true);
  }
}

/// Files that can run, or decide what runs, when the scripts start.
bool _isCode(String name) => const [
  '.py', '.pyw', '.pyc', '.pyd', '.pth', '.so', '.dll', '.dylib', '.exe', //
  '.toml', '.lock', '.sh', '.bat', '.cmd', '.ps1', '.env', '.python-version',
].any(name.toLowerCase().endsWith);

/// One hash over every script and its settings in [folder], or null without
/// `backfill.py`. A device runs the scripts only while this is the value its
/// owner said yes to, so a file that sync or another program changed waits.
/// The environment `uv` makes (`.venv`) and Python's caches are not read.
Future<String?> screenshotScriptsHash(String folder) async {
  if (!File('$folder/backfill.py').existsSync()) return null;
  final lines = <String>[];
  Future<void> visit(Directory dir, String rel) async {
    await for (final entry in dir.list(followLinks: false)) {
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final path = '$rel$name';
      if (await FileSystemEntity.isDirectory(entry.path)) {
        // Dated upload folders hold pictures only.
        if (name == '.venv' ||
            name == '__pycache__' ||
            RegExp(r'^\d+$').hasMatch(name)) {
          continue;
        }
        await visit(Directory(entry.path), '$path/');
      } else if (_isCode(name)) {
        final bytes = await File(entry.path).readAsBytes();
        lines.add('$path ${sha256.convert(bytes)}');
      }
    }
  }

  await visit(Directory(folder), '');
  lines.sort();
  return sha256.convert(utf8.encode(lines.join('\n'))).toString();
}

/// One pull-and-process pass for a non-Mac host: mirror new uploads into
/// [folder], then, when images arrived and the scripts are there, start the
/// same `backfill.py` the Mac's schedule runs. [allowed] is asked with the
/// scripts' hash before every start. Returns the pull result, or null when
/// nothing may run: the scripts are missing or not allowed.
Future<ScreenshotsPullResult?> pullAndProcessScreenshots({
  required NextcloudConfig config,
  required String vault,
  required String folder,
  required Future<bool> Function(String scripts) allowed,
  DateTime? imagesSince,
  Future<String?> Function()? uv,
  Future<void> Function(String uv, String folder, String vault, String scripts)?
  start,
  bool runAnyway = false,
}) async {
  final result = await pullScreenshotUploads(
    config,
    Directory(folder),
    imagesSince: imagesSince,
  );
  // runAnyway: the first pass of a session also catches uploads mirrored
  // earlier but never processed (backfill skips what it already did).
  if (!result.changed && !runAnyway && !_backfillRetry) return result;
  final scripts = await screenshotScriptsHash(folder);
  if (scripts == null || !await allowed(scripts)) return null;
  final uvPath = await (uv ?? findUv)();
  if (uvPath == null) throw StateError('uv not found');
  // Not awaited: a run takes minutes; the next pass must not wait for it.
  unawaited(
    (start ?? startScreenshotsBackfill)(uvPath, folder, vault, scripts),
  );
  return result;
}

bool _backfillRunning = false;
bool _backfillAgain = false;

/// Runs that ended with an error since the last good one. The next passes try
/// again a few times; after that a new picture or a new start does.
int _backfillFailures = 0;
bool get _backfillRetry =>
    !_backfillRunning && _backfillFailures > 0 && _backfillFailures <= 3;

/// Starts `backfill.py` without waiting for it, so a slow model run never
/// blocks the app. One run at a time: images that arrive during a run get a
/// second run when it ends, since the pull will not report them again. Runs
/// only while the scripts are still the allowed ones ([scripts]).
Future<void> startScreenshotsBackfill(
  String uv,
  String folder,
  String vault,
  String scripts,
) async {
  if (_backfillRunning) {
    _backfillAgain = true;
    return;
  }
  _backfillRunning = true;
  try {
    do {
      _backfillAgain = false;
      if (await screenshotScriptsHash(folder) != scripts) return;
      int? exit;
      try {
        exit = await _runBackfill(uv, folder, vault);
      } catch (error, stack) {
        AppLog.instance?.record('read the screenshots', error, stack);
      }
      if (exit == 0) {
        _backfillFailures = 0;
      } else {
        _backfillFailures++;
        AppLog.instance?.record(
          'read the screenshots',
          StateError('The reader ended with ${exit ?? 'an error'}'),
          StackTrace.current,
        );
      }
    } while (_backfillAgain);
  } finally {
    _backfillRunning = false;
  }
}

Future<int> _runBackfill(String uv, String folder, String vault) async {
  final log = File(
    '$folder${Platform.pathSeparator}org.anthorum.screenshots.pc.log',
  );
  final process = await Process.start(
    uv,
    ['run', '--directory', folder, 'python', 'backfill.py', '--vault', vault],
    workingDirectory: folder,
    // config.py reads ai.json (the screenshot model) from VAULT_ROOT, which
    // defaults to the Mac's ~/Nextcloud/TyLogVault.
    environment: {'VAULT_ROOT': vault, 'PYTHONUTF8': '1'},
  );
  final sink = log.openWrite(mode: FileMode.append);
  sink.writeln('--- ${DateTime.now().toUtc().toIso8601String()} backfill');
  try {
    await Future.wait([
      process.stdout.forEach(sink.add),
      process.stderr.forEach(sink.add),
    ]);
    final code = await process.exitCode;
    sink.writeln('--- exit $code');
    return code;
  } finally {
    await sink.close();
  }
}
