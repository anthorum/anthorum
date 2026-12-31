import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show isShareFileName, shareFileExtensions;
import 'package:flutter/services.dart';

import 'import/readable_files.dart';

/// Files the system asks Anthorum to open (docs/sharing.md → Deliveries): a
/// double-clicked `.anthorumshare`, a PDF or an e-book. Android hands its
/// files over as shares instead.
///
/// - Start-up: the paths arrive as `main` arguments (Windows, Linux).
/// - macOS: the app delegate buffers `application(_:openFiles:)` and pokes
///   `filesAvailable` on `org.anthorum.app/open`; Dart drains `pendingFiles`.
///   iOS does the same from its scene delegate.
/// - Linux, app already running: a second start hands its paths to the
///   running copy (GApplication `open`), which uses the same channel.
/// - Windows, app already running: the second start cannot run (single
///   instance), so the runner drops each path as a `.txt` file into
///   [windowsOpenInbox], which the running app watches.
class OpenRequests {
  OpenRequests._();

  static final instance = OpenRequests._();
  static const channel = MethodChannel('org.anthorum.app/open');

  final _paths = <String>[];
  final _changes = StreamController<void>.broadcast();
  StreamSubscription<FileSystemEvent>? _inbox;

  /// Fires when new paths are waiting in [take].
  Stream<void> get changes => _changes.stream;

  void add(Iterable<String> paths) {
    var added = false;
    for (final path in paths) {
      if (path.isEmpty || path.startsWith('-') || _paths.contains(path)) {
        continue;
      }
      _paths.add(path);
      added = true;
    }
    if (added) _changes.add(null);
  }

  /// The waiting paths, emptied.
  List<String> take() {
    final paths = List<String>.of(_paths);
    _paths.clear();
    return paths;
  }

  Future<void> start(List<String> arguments) async {
    add(
      arguments.where(
        (path) =>
            isShareFileName(path) ||
            path.toLowerCase().endsWith('.anthorumsync') ||
            readableExtension(path) != null,
      ),
    );
    if (Platform.isMacOS || Platform.isLinux || Platform.isIOS) {
      channel.setMethodCallHandler((call) async {
        if (call.method == 'filesAvailable') await _drainChannel();
      });
      await _drainChannel();
    }
    if (Platform.isWindows) {
      final inbox = windowsOpenInbox();
      if (inbox != null) await _watchInbox(Directory(inbox));
      final launcher = Platform.environment['ANTHORUM_LAUNCHER'];
      if (launcher != null && launcher.isNotEmpty) {
        unawaited(registerWindowsShareType(launcher));
      }
    }
  }

  Future<void> _drainChannel() async {
    try {
      final files = await channel.invokeListMethod<String>('pendingFiles');
      if (files != null) add(files);
    } on MissingPluginException {
      // An older runner without the channel.
    } on PlatformException {
      // Nothing to open.
    }
  }

  Future<void> _watchInbox(Directory inbox) async {
    try {
      await inbox.create(recursive: true);
      await _readInbox(inbox);
      _inbox = inbox.watch().listen((_) => unawaited(_readInbox(inbox)));
    } on FileSystemException {
      // No inbox: double-click still works when Anthorum is closed.
    }
  }

  Future<void> _readInbox(Directory inbox) async {
    final paths = <String>[];
    await for (final entry in inbox.list()) {
      if (entry is! File || !entry.path.endsWith('.txt')) continue;
      try {
        paths.add((await entry.readAsString()).trim());
        await entry.delete();
      } on FileSystemException {
        // Still being written; the next event reads it.
      }
    }
    add(paths);
  }

  Future<void> dispose() async {
    await _inbox?.cancel();
  }
}

/// `%LOCALAPPDATA%\Anthorum\open-inbox`, shared with `windows/runner/main.cpp`.
/// A test copy (`ANTHORUM_INSTANCE=<name>`) watches `open-inbox-<name>`, so it
/// never takes a file meant for the real app.
String? windowsOpenInbox([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  final local = env['LOCALAPPDATA'];
  if (local == null || local.isEmpty) return null;
  final instance = env['ANTHORUM_INSTANCE']?.trim() ?? '';
  return '$local\\Anthorum\\open-inbox${instance.isEmpty ? '' : '-$instance'}';
}

/// What a double click opens in Anthorum: shares, invitations and changes.
const _ownExtensions = [...shareFileExtensions, 'anthorumsync'];

/// The per-user registry file that makes a double-clicked file of
/// [_ownExtensions] open in Anthorum through [launcher], and offers Anthorum
/// for PDFs and e-books (no admin rights, HKCU only).
String windowsShareTypeRegistry(String launcher) {
  final exe = launcher.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return [
    'Windows Registry Editor Version 5.00',
    '',
    for (final extension in _ownExtensions) ...[
      '[HKEY_CURRENT_USER\\Software\\Classes\\.$extension]',
      '@="Anthorum"',
      '',
    ],
    r'[HKEY_CURRENT_USER\Software\Classes\Anthorum]',
    '@="Anthorum share"',
    '',
    r'[HKEY_CURRENT_USER\Software\Classes\Anthorum\DefaultIcon]',
    '@="\\"$exe\\",0"',
    '',
    r'[HKEY_CURRENT_USER\Software\Classes\Anthorum\shell\open\command]',
    '@="\\"$exe\\" \\"%1\\""',
    '',
    // PDFs and e-books: Anthorum is in "Open with", the default stays.
    r'[HKEY_CURRENT_USER\Software\Classes\Anthorum.Reading]',
    '@="Anthorum"',
    '',
    r'[HKEY_CURRENT_USER\Software\Classes\Anthorum.Reading\shell\open\command]',
    '@="\\"$exe\\" \\"%1\\""',
    '',
    for (final extension in readableExtensions) ...[
      '[HKEY_CURRENT_USER\\Software\\Classes\\.$extension\\OpenWithProgids]',
      '"Anthorum.Reading"=""',
      '',
    ],
  ].join('\r\n');
}

/// Registers Anthorum's own file types for this user when it does not point at
/// [launcher] yet (the launcher moves when the user moves the exe).
Future<void> registerWindowsShareType(String launcher) async {
  try {
    final current = await Process.run('reg', [
      'query',
      r'HKCU\Software\Classes\Anthorum\shell\open\command',
      '/ve',
    ]);
    // An install from before the new extension has the command but not the type.
    final type = await Process.run('reg', [
      'query',
      'HKCU\\Software\\Classes\\.${_ownExtensions.last}',
      '/ve',
    ]);
    final reading = await Process.run('reg', [
      'query',
      'HKCU\\Software\\Classes\\.${readableExtensions.last}\\OpenWithProgids',
      '/v',
      'Anthorum.Reading',
    ]);
    if (current.exitCode == 0 &&
        type.exitCode == 0 &&
        reading.exitCode == 0 &&
        (current.stdout as String).contains('"$launcher" "%1"')) {
      return;
    }
    final file = File(
      '${Directory.systemTemp.path}\\tylog-share-type-$pid.reg',
    );
    // regedit files are UTF-16 LE with a byte order mark.
    final text = windowsShareTypeRegistry(launcher);
    final bytes = <int>[0xFF, 0xFE];
    for (final unit in text.codeUnits) {
      bytes
        ..add(unit & 0xFF)
        ..add(unit >> 8);
    }
    await file.writeAsBytes(bytes);
    await Process.run('reg', ['import', file.path]);
    await file.delete();
  } on Object {
    // Opening from Vaults -> Open shared file still works.
  }
}
