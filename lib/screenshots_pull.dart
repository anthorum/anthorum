import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'nextcloud_sync.dart' show NextcloudConfig;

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

/// Files the pull mirrors: the uploads themselves, and the processing
/// scripts that live beside them (`ollama_ocr.py`, `backfill.py`, their
/// `pyproject.toml`/`uv.lock`), so a PC can run the same job as the Mac.
bool screenshotsPullWants(String path) {
  final name = path.split('/').last.toLowerCase();
  if (name.startsWith('.')) return false;
  // The processor's own outputs and state stay per machine.
  if (name.endsWith('.log') || name.endsWith('.plist')) return false;
  const exts = [
    '.png', '.jpg', '.jpeg', '.webp', '.heic', //
    '.py', '.toml', '.lock', '.json', '.txt', '.md', '.yaml', '.yml',
  ];
  // Uploads at any depth, scripts and config only at the top: the Mac's run
  // outputs, benchmarks and backups beside them are not needed to process.
  return exts.any(name.endsWith) &&
      (!path.contains('/') || _isImage(path)) &&
      !path.contains('__pycache__');
}

bool _isImage(String path) => const [
  '.png', '.jpg', '.jpeg', '.webp', '.heic', //
].any(path.toLowerCase().endsWith);

/// Mirrors [screenshotsRemoteFolder] from the vault's Nextcloud account into
/// [local], download only: nothing on the server is changed or deleted, and
/// nothing local is deleted. A file is fetched when it is missing locally or
/// its size differs, so a re-run after an interruption resumes. With
/// [imagesSince], older uploads are left on the server: they were processed
/// already (by the Mac), and the PC should not fetch years of history.
///
/// Uses the login TyLog's vault sync already holds; the folder sits next to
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
  final http = client ?? HttpClient();
  final auth =
      'Basic ${base64Encode(utf8.encode('${config.username.trim()}:${config.password}'))}';
  final root = config.filesUri.resolve(
    '${remoteFolder.split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/')}/',
  );
  try {
    final entries = <_Entry>[];
    Future<void> visit(String rel, int depth) async {
      final uri = root.resolve(rel);
      final request = await http.openUrl('PROPFIND', uri);
      request.headers
        ..set(HttpHeaders.authorizationHeader, auth)
        ..set('Depth', '1')
        ..contentType = ContentType('application', 'xml', charset: 'utf-8');
      request.write(
        '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop>'
        '<d:resourcetype/><d:getcontentlength/><d:getlastmodified/>'
        '</d:prop></d:propfind>',
      );
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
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
      if (await file.exists() &&
          (entry.size == null || await file.length() == entry.size)) {
        continue;
      }
      final request = await http.getUrl(
        root.resolve(entry.path.split('/').map(Uri.encodeComponent).join('/')),
      );
      request.headers.set(HttpHeaders.authorizationHeader, auth);
      final response = await request.close();
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw HttpException(
          'Download ${entry.path} failed (${response.statusCode})',
        );
      }
      await file.parent.create(recursive: true);
      final part = File('${file.path}.part');
      await response.pipe(part.openWrite());
      if (entry.size != null && await part.length() != entry.size) {
        await part.delete();
        throw HttpException('Download ${entry.path} was cut short');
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
  for (final match in RegExp(
    r'<[^:>]*:?response[^>]*>(.*?)</[^:>]*:?response>',
    dotAll: true,
  ).allMatches(body)) {
    final block = match.group(1)!;
    String? tag(String name) => RegExp(
      '<[^:>]*:?$name[^>]*>(.*?)</[^:>]*:?$name>',
      dotAll: true,
    ).firstMatch(block)?.group(1)?.trim();
    final href = tag('href');
    if (href == null) continue;
    var path = Uri.decodeComponent(Uri.parse(href).path);
    if (!path.startsWith(rootDecoded)) continue;
    path = path.substring(rootDecoded.length);
    final isFolder = RegExp(r'<[^:>]*:?collection\s*/?>').hasMatch(block);
    final modified = tag('getlastmodified');
    items.add((
      path: path,
      isFolder: isFolder,
      size: int.tryParse(tag('getcontentlength') ?? ''),
      modified: modified == null ? null : _parseHttpDate(modified),
    ));
  }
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

/// Where this PC keeps its own screenshots: Windows (Win+PrtScn and the
/// Snipping Tool) and GNOME save to Pictures/Screenshots, and OneDrive can
/// move Pictures under itself.
List<Directory> localScreenshotFolders(String home) => [
  for (final path in [
    '$home/Pictures/Screenshots',
    '$home/OneDrive/Pictures/Screenshots',
  ])
    Directory(path.replaceAll('/', Platform.pathSeparator)),
];

/// Uploads this PC's own screenshots taken since [since] into the phone's
/// upload folder, dated like the phone's (`2026/12/<name>`), so the same pull
/// and backfill handle them and the server keeps every shot. Upload only:
/// nothing is deleted. A shot already in the local [mirror] at that path was
/// uploaded before (the pull brings each upload back), so it is skipped.
/// Returns the relative paths uploaded.
Future<List<String>> pushLocalScreenshots(
  NextcloudConfig config, {
  required List<Directory> sources,
  required Directory mirror,
  required DateTime since,
  String remoteFolder = screenshotsRemoteFolder,
  HttpClient? client,
}) async {
  final pending = <(File, String)>[];
  for (final source in sources) {
    if (!await source.exists()) continue;
    await for (final entity in source.list(followLinks: false)) {
      if (entity is! File || !_isImage(entity.path)) continue;
      final modified = await entity.lastModified();
      if (modified.isBefore(since)) continue;
      final name = entity.uri.pathSegments.last;
      final local = modified.toLocal();
      final rel =
          '${local.year}/${local.month.toString().padLeft(2, '0')}/$name';
      final mirrored = File(
        [mirror.path, ...rel.split('/')].join(Platform.pathSeparator),
      );
      if (await mirrored.exists()) continue;
      pending.add((entity, rel));
    }
  }
  if (pending.isEmpty) return const [];
  if (config.isWebDav) {
    throw StateError('Screenshot uploads need a Nextcloud account');
  }
  final http = client ?? HttpClient();
  final auth =
      'Basic ${base64Encode(utf8.encode('${config.username.trim()}:${config.password}'))}';
  final root = config.filesUri.resolve(
    '${remoteFolder.split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/')}/',
  );
  final made = <String>{};
  Future<void> mkcol(String rel) async {
    if (!made.add(rel)) return;
    final request = await http.openUrl('MKCOL', root.resolve(rel));
    request.headers.set(HttpHeaders.authorizationHeader, auth);
    final response = await request.close();
    await response.drain<void>();
    // 405: it exists already.
    if (response.statusCode != 201 && response.statusCode != 405) {
      throw HttpException(
        'Creating $remoteFolder/$rel failed (${response.statusCode})',
      );
    }
  }

  try {
    final uploaded = <String>[];
    for (final (file, rel) in pending) {
      final parts = rel.split('/');
      // Folders first: the upload root, then year, then month.
      await mkcol('');
      await mkcol('${parts[0]}/');
      await mkcol('${parts[0]}/${parts[1]}/');
      final request = await http.openUrl(
        'PUT',
        root.resolve(parts.map(Uri.encodeComponent).join('/')),
      );
      request.headers
        ..set(HttpHeaders.authorizationHeader, auth)
        ..contentLength = await file.length();
      await request.addStream(file.openRead());
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode != 201 && response.statusCode != 204) {
        throw HttpException('Upload $rel failed (${response.statusCode})');
      }
      uploaded.add(rel);
    }
    return uploaded;
  } finally {
    if (client == null) http.close(force: true);
  }
}

/// One pull-and-process pass for a non-Mac host: upload this PC's own new
/// screenshots from [localSources] (when [imagesSince] is known, so years of
/// old shots stay put), mirror new uploads into [folder], then, when images arrived and the scripts are there, start the
/// same `backfill.py` the Mac's schedule runs. Returns the pull result, or
/// null when the scripts are missing (nothing to run yet).
Future<ScreenshotsPullResult?> pullAndProcessScreenshots({
  required NextcloudConfig config,
  required String vault,
  required String folder,
  DateTime? imagesSince,
  Future<String?> Function()? uv,
  Future<void> Function(String uv, String folder, String vault)? start,
  bool runAnyway = false,
  List<Directory> localSources = const [],
}) async {
  // This PC's own screenshots go up first, so this same pass pulls them
  // back into the mirror and processes them with the phone's.
  if (imagesSince != null && localSources.isNotEmpty) {
    await pushLocalScreenshots(
      config,
      sources: localSources,
      mirror: Directory(folder),
      since: imagesSince,
    );
  }
  final result = await pullScreenshotUploads(
    config,
    Directory(folder),
    imagesSince: imagesSince,
  );
  final images = result.downloaded.where(_isImage).toList();
  // runAnyway: the first pass of a session also catches uploads mirrored
  // earlier but never processed (backfill skips what it already did).
  if (images.isEmpty && !runAnyway) return result;
  if (!File('$folder/backfill.py').existsSync()) return null;
  final uvPath = await (uv ?? findUvAnywhere)();
  if (uvPath == null) throw StateError('uv not found');
  // Not awaited: a run takes minutes; the next pass must not wait for it.
  unawaited((start ?? startScreenshotsBackfill)(uvPath, folder, vault));
  return result;
}

/// `findUv` plus the Windows install locations (`uv.exe`).
Future<String?> findUvAnywhere({String? home}) async {
  final dir =
      home ??
      Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'];
  for (final path in [
    if (!Platform.isWindows) ...['/opt/homebrew/bin/uv', '/usr/local/bin/uv'],
    if (dir != null) ...[
      '$dir/.local/bin/uv${Platform.isWindows ? '.exe' : ''}',
      '$dir/.cargo/bin/uv${Platform.isWindows ? '.exe' : ''}',
    ],
  ]) {
    if (await File(path).exists()) return path;
  }
  return null;
}

bool _backfillRunning = false;
bool _backfillAgain = false;

/// Starts `backfill.py` without waiting for it, so a slow model run never
/// blocks the app. One run at a time: images that arrive during a run get a
/// second run when it ends, since the pull will not report them again.
Future<void> startScreenshotsBackfill(
  String uv,
  String folder,
  String vault,
) async {
  if (_backfillRunning) {
    _backfillAgain = true;
    return;
  }
  _backfillRunning = true;
  try {
    do {
      _backfillAgain = false;
      await _runBackfill(uv, folder, vault);
    } while (_backfillAgain);
  } finally {
    _backfillRunning = false;
  }
}

Future<void> _runBackfill(String uv, String folder, String vault) async {
  final log = File(
    '$folder${Platform.pathSeparator}org.tylog.screenshots.pc.log',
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
    sink.writeln('--- exit ${await process.exitCode}');
  } finally {
    await sink.close();
  }
}
