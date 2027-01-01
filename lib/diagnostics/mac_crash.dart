// Feature: vaults
import 'dart:convert';
import 'dart:io';

/// What an error report may hold of one macOS crash file (`.ips`): one JSON
/// line, then a JSON body. Only the fields named here leave the file, and every
/// text must have the shape of what it claims to be. Null when it is not such
/// a file.
Map<String, Object?>? readMacCrash(String ips) {
  try {
    final split = ips.indexOf('\n');
    final header = jsonDecode(ips.substring(0, split)) as Map;
    final body = jsonDecode(ips.substring(split + 1)) as Map;
    final exception = body['exception'] as Map;
    final termination = body['termination'];
    final threads = body['threads'] as List;
    final thread = threads[body['faultingThread'] as int] as Map;
    final used = body['usedImages'] as List;

    final frames = <String>[];
    final images = <String, String>{};
    for (final frame in (thread['frames'] as List).take(60).cast<Map>()) {
      final index = frame['imageIndex'];
      final image = index is int && index >= 0 && index < used.length
          ? used[index] as Map
          : const {};
      // Another program's library says what else the person has installed.
      final ours = _only(image['path'], _oursOrSystem) != null;
      final rawName = image['name'];
      final name =
          _only(
            ours && rawName is String ? rawName.split('/').last : null,
            _library,
          ) ??
          '?';
      final uuid = ours ? _only(image['uuid'], _uuid) : null;
      if (uuid != null) images[name] = uuid;
      final offset = frame['imageOffset'];
      final symbol = ours ? _only(frame['symbol'], _symbol) : null;
      frames.add(
        [
          name,
          if (offset is int) '+0x${offset.toRadixString(16)}',
          ?symbol,
        ].join(' '),
      );
    }

    final time = body['captureTime'] ?? header['timestamp'];
    final code = termination is Map ? termination['code'] : null;
    final queue = _only(thread['queue'], _queue);
    return {
      // UTC, so the time zone stays at home.
      'at': time is String
          ? DateTime.tryParse(time)?.toUtc().toIso8601String()
          : null,
      'version': _only(header['app_version'], _word),
      'build': _only(header['build_version'], _word),
      'exception': _only(exception['type'], _word),
      'signal': _only(exception['signal'], _word),
      'namespace': termination is Map
          ? _only(termination['namespace'], _word)
          : null,
      'code': code is int ? code : null,
      'queue': ?queue,
      'frames': frames,
      'images': images,
    };
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  } on RangeError {
    return null;
  }
}

final _word = RegExp(r'^[\w.()-]{1,40}$');
// The data volume also hangs under /System, with the person's own folders.
final _oursOrSystem = RegExp(
  r'^(/System/(?!Volumes/Data/)|/usr/lib/|.*/Anthorum\.app/Contents/)',
);
// A program or a library, never a document: no space and no other ending.
final _library = RegExp(r'^[\w+-]+(\.[\w+-]+)*?(\.dylib|\.so)?$');
// No path: it could name a folder of the build.
final _symbol = RegExp(r'^[\w:<>,()&*~\[\] +.$=-]{1,300}$');
final _uuid = RegExp(r'^[0-9a-fA-F-]{32,36}$');
final _queue = RegExp(r'^(com\.apple|io\.flutter)\.[\w.()-]{1,80}$');

String? _only(Object? value, RegExp shape) =>
    value is String && shape.hasMatch(value) ? value : null;

/// The app's crashes written after [since]: the 3 newest, newest last. Empty on
/// any failure, and on another system unless a [folder] is given.
Future<List<Map<String, Object?>>> macCrashesSince(
  DateTime since, {
  Directory? folder,
}) async {
  try {
    if (folder == null) {
      final home = Platform.environment['HOME'];
      if (!Platform.isMacOS || home == null) return [];
      folder = Directory('$home/Library/Logs/DiagnosticReports');
    }
    final files = <(DateTime, File)>[];
    await for (final entry in folder.list()) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (!name.startsWith('Anthorum-') || !name.endsWith('.ips')) continue;
      final changed = await entry.lastModified();
      if (changed.isAfter(since)) files.add((changed, entry));
    }
    files.sort((a, b) => b.$1.compareTo(a.$1));
    final crashes = <Map<String, Object?>>[];
    for (final (_, file) in files) {
      final crash = readMacCrash(await file.readAsString());
      if (crash != null) crashes.add(crash);
      if (crashes.length == 3) break;
    }
    return crashes.reversed.toList();
  } on FileSystemException {
    return [];
  }
}
