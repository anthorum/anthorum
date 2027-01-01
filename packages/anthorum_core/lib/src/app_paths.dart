import 'dart:convert';
import 'dart:io';

import 'storage.dart' show writeFileAtomicSync;

/// Where Anthorum keeps files outside a vault (docs/app-folders.md).
///
/// On a computer everything lives in one folder the person chose on the first
/// start, the Anthorum folder ([anthorum]; default `Documents/Anthorum`).
/// Copying it is a full backup:
///
/// - `<anthorum>/System` ([support]): settings, database, backups, logs and
///   cache. Flutter's app-support folder is pointed here.
/// - `<anthorum>/Vault`: the first vault. Other vaults can live anywhere.
///
/// Outside it, only what must not travel with a copy: [machine], the OS app
/// folder, holds the worker key mirror (plain text, so never in a backup) and
/// developer tooling (installed Mac workers, the CLI's Typst copy, benchmark
/// output). A non-default Anthorum folder is remembered by one pointer:
/// `HKCU\Software\Anthorum\Home` on Windows, `defaults` key `AnthorumHome` of
/// `org.anthorum.app` on macOS, `~/.config/anthorum/home` on Linux.
class AppPaths {
  const AppPaths({
    required this.anthorum,
    required this.machine,
    required this.home,
    required this.separator,
    this.supportOverride,
  });

  /// The Anthorum folder.
  final String anthorum;

  /// The OS app folder for machine-only files (keys mirror, dev tooling).
  final String machine;

  /// The person's home folder.
  final String home;
  final String separator;

  /// `ANTHORUM_APP_DIR`, when set.
  final String? supportOverride;

  String join(String base, String child) => '$base$separator$child';

  /// `<anthorum>/System`: app state (`ANTHORUM_APP_DIR` overrides it).
  String get support => supportOverride ?? join(anthorum, 'System');

  /// `<anthorum>/Vault`: where a first vault is made.
  String get firstVault => join(anthorum, 'Vault');

  String get cache => join(support, 'cache');
  String get logs => join(support, 'logs');

  /// `support/bin`: the command-line tool, copied from the app bundle
  /// (docs/app-folders.md → Command line).
  String get bin => join(support, 'bin');

  /// `support/backups`: one folder per backup, `<what>-<stamp>`.
  String get backups => join(support, 'backups');

  /// `machine/keys.json`: API keys mirrored for the workers (owner-only).
  String get keys => join(machine, 'keys.json');

  /// The name this computer's command line signs its shared index with. In the
  /// machine folder: a copy of the Anthorum folder is another computer.
  String get cliDeviceId => join(supportOverride ?? machine, 'cli-device-id');

  /// `machine/mcp-door`: for each vault the hashes of the key and the tokens of
  /// `anthorum mcp --http` (owner-only). Never in the vault, which syncs.
  String get mcpDoor => join(supportOverride ?? machine, 'mcp-door');

  /// `machine/workers`: installed worker scripts and their state.
  String get workers => join(machine, 'workers');

  /// `machine/dev`: developer tool output (benchmarks, persona runs).
  String get dev => join(machine, 'dev');

  /// `machine/typst`: the CLI's Typst package copy.
  String get typst => join(machine, 'typst');

  static final _cache = <String, AppPaths?>{};

  /// Forgets the resolved folders, after the Anthorum folder changed.
  static void reset() => _cache.clear();

  /// Null when the home folder is unknown or the platform is unsupported.
  /// [pointer] replaces the OS pointer lookup (tests).
  static AppPaths? resolve({
    Map<String, String>? environment,
    String? os,
    String? Function()? pointer,
  }) {
    if (environment == null && os == null && pointer == null) {
      return _cache.putIfAbsent(
        '',
        () => _resolve(
          Platform.environment,
          Platform.operatingSystem,
          () => readHomePointer(),
        ),
      );
    }
    final platform = os ?? Platform.operatingSystem;
    return _resolve(
      environment ?? Platform.environment,
      platform,
      pointer ?? () => null,
    );
  }

  static AppPaths? _resolve(
    Map<String, String> env,
    String platform,
    String? Function() pointer,
  ) {
    String? nonEmpty(String key) {
      final value = env[key]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    final override = nonEmpty('ANTHORUM_APP_DIR');
    String chosen(String fallback) =>
        nonEmpty('ANTHORUM_HOME') ?? pointer() ?? fallback;
    switch (platform) {
      case 'macos':
        final home = nonEmpty('HOME');
        if (home == null) return null;
        return AppPaths(
          anthorum: chosen('$home/Documents/Anthorum'),
          machine: '$home/Library/Application Support/org.anthorum.app',
          home: home,
          separator: '/',
          supportOverride: override,
        );
      case 'windows':
        final home = nonEmpty('USERPROFILE');
        if (home == null) return null;
        final local = nonEmpty('LOCALAPPDATA') ?? '$home\\AppData\\Local';
        return AppPaths(
          anthorum: chosen('$home\\Documents\\Anthorum'),
          machine: '$local\\Anthorum',
          home: home,
          separator: '\\',
          supportOverride: override,
        );
      case 'linux':
        final home = nonEmpty('HOME');
        if (home == null) return null;
        final data = nonEmpty('XDG_DATA_HOME') ?? '$home/.local/share';
        return AppPaths(
          anthorum: chosen('$home/Documents/Anthorum'),
          machine: '$data/org.anthorum.app',
          home: home,
          separator: '/',
          supportOverride: override,
        );
    }
    return null;
  }

  /// [resolve] or a temp folder, for callers that must write somewhere.
  static AppPaths current() =>
      resolve() ??
      AppPaths(
        anthorum: '${Directory.systemTemp.path}/anthorum',
        machine: '${Directory.systemTemp.path}/anthorum/machine',
        home: Directory.systemTemp.path,
        separator: Platform.pathSeparator,
      );

  /// The OS app-support folder Flutter used before the Anthorum folder
  /// (and still uses on phones). Its contents move into [support] once.
  String get previousSupport => switch (separator) {
    '\\' =>
      '${_env('APPDATA') ?? '$home\\AppData\\Roaming'}'
          '\\org.anthorum\\Anthorum',
    _ => machine,
  };

  static String? _env(String key) {
    final value = Platform.environment[key]?.trim();
    return value == null || value.isEmpty ? null : value;
  }
}

/// Runs a system tool; tests pass their own.
typedef RunProcess = ProcessResult Function(String, List<String>);

/// The non-default Anthorum folder this computer remembers, or null.
///
/// Waits for a small system tool on Windows and macOS, so call it once at the
/// start: nothing can be read before the folder is known.
String? readHomePointer({
  String? os,
  Map<String, String>? environment,
  RunProcess run = Process.runSync,
}) {
  final platform = os ?? Platform.operatingSystem;
  final env = environment ?? Platform.environment;
  try {
    switch (platform) {
      case 'windows':
        final result = run('reg', [
          'query',
          r'HKCU\Software\Anthorum',
          '/v',
          'Home',
        ]);
        if (result.exitCode != 0) return null;
        final match = RegExp(
          r'Home\s+REG_SZ\s+(.+)',
        ).firstMatch('${result.stdout}');
        final path = match?.group(1)?.trim();
        if (path == null) return null;
        // `reg` prints letters outside this computer's old code page as others
        // or as `?`. A plain name of a folder that is there needs no second
        // look, which takes half a second.
        if (!RegExp(r'[^\x20-\x7e]|\?').hasMatch(path) &&
            Directory(path).existsSync()) {
          return path;
        }
        return _registryHome(run) ?? path;
      case 'macos':
        final result = run('defaults', [
          'read',
          'org.anthorum.app',
          'AnthorumHome',
        ]);
        if (result.exitCode != 0) return null;
        final value = '${result.stdout}'.trim();
        return value.isEmpty ? null : value;
      case 'linux':
        final file = File(_linuxPointerPath(env) ?? '');
        if (!file.existsSync()) return null;
        final value = file.readAsStringSync().trim();
        return value.isEmpty ? null : value;
    }
  } on Object {
    return null;
  }
  return null;
}

/// The remembered folder letter by letter: PowerShell hands it over as bytes.
String? _registryHome(RunProcess run) {
  try {
    final result = run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r"$v = (Get-ItemProperty 'HKCU:\Software\Anthorum').Home; "
          r'[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($v))',
    ]);
    if (result.exitCode != 0) return null;
    final path = utf8.decode(base64.decode('${result.stdout}'.trim())).trim();
    return path.isEmpty ? null : path;
  } on Exception {
    return null; // No PowerShell, or not its answer.
  }
}

/// Remembers [path] as the Anthorum folder; null forgets it (the default).
/// Throws a [FileSystemException] when the computer did not take it: the next
/// start would silently use another folder.
void writeHomePointer(
  String? path, {
  String? os,
  RunProcess run = Process.runSync,
}) {
  final platform = os ?? Platform.operatingSystem;
  void save(String tool, List<String> arguments) {
    final result = run(tool, arguments);
    if (result.exitCode == 0) return;
    // Forgetting what was never remembered also fails, and is fine.
    if (path == null && readHomePointer(os: platform, run: run) == null) return;
    throw FileSystemException(
      'This computer could not remember the Anthorum folder '
      '(${'${result.stderr}'.trim()})',
      path ?? '',
    );
  }

  switch (platform) {
    case 'windows':
      const key = [r'HKCU\Software\Anthorum', '/v', 'Home'];
      save(
        'reg',
        path == null
            ? ['delete', ...key, '/f']
            : ['add', ...key, '/t', 'REG_SZ', '/d', path, '/f'],
      );
    case 'macos':
      const key = ['org.anthorum.app', 'AnthorumHome'];
      save(
        'defaults',
        path == null ? ['delete', ...key] : ['write', ...key, path],
      );
    case 'linux':
      final file = File(_linuxPointerPath(Platform.environment) ?? '');
      if (file.path.isEmpty) return;
      if (path == null) {
        if (file.existsSync()) file.deleteSync();
      } else {
        writeFileAtomicSync(file, utf8.encode('$path\n'));
      }
  }
  AppPaths.reset();
}

String? _linuxPointerPath(Map<String, String> env) {
  final config = env['XDG_CONFIG_HOME']?.trim();
  final home = env['HOME']?.trim();
  if (config != null && config.isNotEmpty) return '$config/anthorum/home';
  if (home == null || home.isEmpty) return null;
  return '$home/.config/anthorum/home';
}

/// One old TyLog path and where it belongs now. [to] null means delete
/// (only used for locks and links the new version recreates).
class LegacyMove {
  const LegacyMove(this.from, this.to);

  final String from;
  final String? to;

  @override
  String toString() => to == null ? 'delete $from' : 'move $from -> $to';
}

/// The old TyLog paths outside the vault that exist on this machine.
///
/// Notes are never touched: only app state, backups, logs and dev output.
/// `~/.tylog/worker`, `~/.tylog/lab`, `~/.local/bin/tylog` and
/// `~/.local/share/tylog` are not moved: a LaunchAgent may still run them.
/// `make install-indexer` and the install scripts reinstall them in the new
/// places and remove the old copies; [legacyLeftovers] lists them until then.
List<LegacyMove> legacyMoves(AppPaths paths) {
  final home = paths.home;
  final s = paths.separator;
  final old = '$home$s.tylog';
  final moves = <LegacyMove>[
    // Old workers in ~/.tylog/worker still read the old key file; it moves
    // once tool/install_worker.sh has reinstalled them.
    if (!Directory('$old${s}worker').existsSync())
      LegacyMove('$old${s}keys.json', paths.keys),
    LegacyMove('$old${s}backups', paths.backups),
    for (final dev in const [
      'gold',
      'asr-bakeoff',
      'heal-parity',
      'w44-vault',
      'status',
    ])
      LegacyMove('$old$s$dev', paths.join(paths.dev, dev)),
    LegacyMove(
      '$home$s.tylog-cluster-state.json',
      paths.join(paths.support, 'cluster-state.json'),
    ),
    LegacyMove(
      '$home$s.tylog-screenshots-pull.log',
      paths.join(paths.logs, 'screenshots-pull.log'),
    ),
    LegacyMove(
      '$home$s.tylog-enrich-state.json',
      paths.join(paths.workers, 'enrich-state.json'),
    ),
    LegacyMove(
      '$home$s.tylog-transcribe-state.json',
      paths.join(paths.workers, 'transcribe-state.json'),
    ),
    LegacyMove('$home$s.tylog-enrich.lock', null),
  ];
  return [
    for (final move in moves)
      if (FileSystemEntity.typeSync(move.from, followLinks: false) !=
          FileSystemEntityType.notFound)
        move,
  ];
}

/// Old paths that [applyLegacyMoves] leaves for a person to check: anything
/// still in `~/.tylog`, `~/.local/share/tylog`, and old app-data folders.
List<String> legacyLeftovers(AppPaths paths) {
  final s = paths.separator;
  final candidates = [
    '${paths.home}$s.tylog',
    if (s == '/') '${paths.home}/.local/share/tylog',
  ];
  final left = <String>[];
  for (final path in candidates) {
    final dir = Directory(path);
    if (!dir.existsSync()) continue;
    final children = dir.listSync();
    if (children.isEmpty) continue;
    left.addAll(children.map((entry) => entry.path));
  }
  return left..sort();
}

/// Moves each [LegacyMove]: rename, or copy then delete across volumes.
/// An existing target is kept; a folder is merged child by child. Returns
/// one line per action. Never throws for a single failed path.
List<String> applyLegacyMoves(List<LegacyMove> moves, AppPaths paths) {
  final report = <String>[];
  for (final move in moves) {
    try {
      final to = move.to;
      if (to == null) {
        final link = Link(move.from);
        if (link.existsSync()) {
          link.deleteSync();
        } else {
          File(move.from).deleteSync();
        }
        report.add('deleted ${move.from}');
        continue;
      }
      _move(move.from, to);
      report.add('moved ${move.from} -> $to');
    } on FileSystemException catch (error) {
      report.add('kept ${move.from}: ${error.message}');
    }
  }
  // Empty old folders go; non-empty ones are left and listed as leftovers.
  for (final dir in [
    '${paths.home}${paths.separator}.tylog',
    if (paths.separator == '/') '${paths.home}/.local/share/tylog',
  ]) {
    final directory = Directory(dir);
    try {
      if (directory.existsSync() && directory.listSync().isEmpty) {
        directory.deleteSync();
        report.add('deleted empty $dir');
      }
    } on FileSystemException {
      // Left for the leftovers list.
    }
  }
  return report;
}

/// [whole] are folders that are never mixed with one that has their name
/// already; [moved] gets the folders that are now complete at their new place.
void _move(
  String from,
  String to, {
  Set<String> whole = const {},
  Set<String>? moved,
}) {
  final type = FileSystemEntity.typeSync(from, followLinks: false);
  if (type == FileSystemEntityType.directory) {
    final target = Directory(to);
    if (!target.existsSync()) {
      target.parent.createSync(recursive: true);
      try {
        Directory(from).renameSync(to);
      } on FileSystemException {
        _copyFolder(from, to);
      }
      moved?.add(from);
      return;
    }
    if (whole.contains(from)) {
      throw FileSystemException('target exists', to);
    }
    FileSystemException? kept;
    for (final child in Directory(from).listSync(followLinks: false)) {
      final name = child.uri.pathSegments.lastWhere((p) => p.isNotEmpty);
      try {
        _move(
          child.path,
          '$to${Platform.pathSeparator}$name',
          whole: whole,
          moved: moved,
        );
      } on FileSystemException catch (error) {
        kept ??= error;
      }
    }
    if (kept != null) throw kept;
    Directory(from).deleteSync();
    return;
  }
  final target = File(to);
  if (FileSystemEntity.typeSync(to, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw FileSystemException('target exists', to);
  }
  target.parent.createSync(recursive: true);
  try {
    File(from).renameSync(to);
  } on FileSystemException {
    // Another volume. The copy gets its name only when it is whole: half a
    // file under [to] would be taken for the moved one at the next start.
    final part = File('$to.part');
    try {
      File(from).copySync(part.path);
      if (part.lengthSync() != File(from).lengthSync()) {
        throw FileSystemException('copy size differs', to);
      }
      part.renameSync(to);
    } on FileSystemException {
      if (part.existsSync()) part.deleteSync();
      rethrow;
    }
    File(from).deleteSync();
  }
}

/// Moves the folder [from] to another volume, whole or not at all: it gets the
/// name [to] when every file is there, and only then the old one goes.
void _copyFolder(String from, String to) {
  final part = Directory('$to.part');
  void copy(Directory source, String target) {
    Directory(target).createSync();
    for (final child in source.listSync(followLinks: false)) {
      final name = child.uri.pathSegments.lastWhere((p) => p.isNotEmpty);
      final path = '$target${Platform.pathSeparator}$name';
      switch (child) {
        case Link():
          Link(path).createSync(child.targetSync());
        case Directory():
          copy(child, path);
        case File():
          child.copySync(path);
          if (File(path).lengthSync() != child.lengthSync()) {
            throw FileSystemException('copy size differs', path);
          }
      }
    }
  }

  try {
    // Left by a move that was cut short.
    if (part.existsSync()) part.deleteSync(recursive: true);
    copy(Directory(from), part.path);
    part.renameSync(to);
  } on FileSystemException {
    if (part.existsSync()) part.deleteSync(recursive: true);
    rethrow;
  }
  try {
    Directory(from).deleteSync(recursive: true);
  } on FileSystemException {
    // The new one is whole and in use; what stays is only a copy.
  }
}

/// Whether [support] holds anything a person's use of Anthorum wrote. 0.43.0
/// opened its database (and logged a screenshot pass) before the first-start
/// choice, so a `System` folder with only `tylog.db` files and
/// `logs/screenshots-pull.log` in it was made by the app, not chosen.
bool homeFolderInUse(String support) {
  final dir = Directory(support);
  if (!dir.existsSync()) return false;
  for (final child in dir.listSync(followLinks: false)) {
    final name = child.uri.pathSegments.lastWhere((p) => p.isNotEmpty);
    if (_databaseFile.hasMatch(name)) continue;
    // 0.43.0 also logged its screenshot pass 20 s after start.
    if (name == 'logs' && child is Directory) {
      final logs = child.listSync(followLinks: false);
      if (logs.every((log) => log.path.endsWith('screenshots-pull.log'))) {
        continue;
      }
    }
    return true;
  }
  return false;
}

final _databaseFile = RegExp(r'^tylog\.db(-wal|-shm|-journal)?$');

/// 0.43.0 opened `tylog.db` in [AppPaths.support] before moving the old app
/// state, so the old database (index, saved revisions) stayed behind while
/// the app used a new, nearly empty one. When the old folder still holds a
/// larger `tylog.db`, the new one is renamed aside (never deleted) so the
/// old one moves in.
List<String> _setAsideEarlyDatabase(AppPaths paths) {
  final s = paths.separator;
  final oldDb = File('${paths.previousSupport}${s}tylog.db');
  final newDb = File('${paths.support}${s}tylog.db');
  if (!oldDb.existsSync() || !newDb.existsSync()) return const [];
  int size(String base) => [
    for (final suffix in const ['', '-wal'])
      if (File('$base$suffix').existsSync()) File('$base$suffix').lengthSync(),
  ].fold(0, (a, b) => a + b);
  if (size(oldDb.path) <= size(newDb.path)) return const [];
  final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
  final report = <String>[];
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final file = File('${newDb.path}$suffix');
    if (!file.existsSync()) continue;
    final aside = '${paths.support}${s}tylog-early-$stamp.db$suffix';
    file.renameSync(aside);
    report.add('set aside ${file.path} as $aside');
  }
  return report;
}

/// Files in the OS app folder that stay there: they must not travel with a
/// copy of the Anthorum folder, or only developer tooling uses them.
const machineOnly = {
  'keys.json',
  'secrets.json',
  'cli-device-id',
  'mcp-door',
  'workers',
  'jobs',
  'typst',
  'dev',
};

/// The folders of the vaults in the first of [registries] that is there.
List<String> _vaultPaths(List<File> registries) {
  for (final file in registries) {
    if (!file.existsSync()) continue;
    try {
      final json = jsonDecode(file.readAsStringSync());
      return [
        if (json is Map && json['vaults'] is List)
          for (final vault in json['vaults'] as List)
            if (vault is Map && vault['path'] is String)
              vault['path'] as String,
      ];
    } on FormatException {
      return const []; // The app reports a broken vaults.json itself.
    }
  }
  return const [];
}

/// Moves the app state Flutter kept in the OS app-support folder (and
/// `vaults.json` from Documents) into the Anthorum folder's `System`, once.
/// App-local vault paths in `vaults.json` follow. A file already in `System`
/// wins; returns one line per action.
List<String> adoptPreviousSupport(AppPaths paths, {String? documents}) {
  final report = <String>[];
  final old = Directory(paths.previousSupport);
  final s = paths.separator;
  final oldVaults = '${paths.previousSupport}${s}vaults$s';
  final registry = File('${paths.support}${s}vaults.json');
  final oldRegistry = documents == null
      ? null
      : File('$documents${Platform.pathSeparator}vaults.json');
  final inUse = _vaultPaths([
    registry,
    File('${paths.previousSupport}${s}vaults.json'),
    ?oldRegistry,
  ]).where((path) => path.startsWith(oldVaults)).toSet();
  final moved = <String>{};
  if (old.existsSync() && old.path != paths.support) {
    try {
      report.addAll(_setAsideEarlyDatabase(paths));
    } on FileSystemException catch (error) {
      report.add('kept the early tylog.db: ${error.message}');
    }
    for (final child in old.listSync(followLinks: false)) {
      final name = child.uri.pathSegments.lastWhere((p) => p.isNotEmpty);
      if (paths.previousSupport == paths.machine &&
          machineOnly.contains(name)) {
        continue;
      }
      try {
        _move(
          child.path,
          '${paths.support}$s$name',
          whole: inUse,
          moved: moved,
        );
        report.add('moved ${child.path}');
      } on FileSystemException catch (error) {
        report.add('kept ${child.path}: ${error.message}');
      }
    }
    try {
      if (old.listSync().isEmpty) old.deleteSync();
      // Windows: drop the empty org.anthorum folder in Roaming too.
      final parent = old.parent;
      if (s == '\\' && parent.existsSync() && parent.listSync().isEmpty) {
        parent.deleteSync();
      }
    } on FileSystemException {
      // Still in use; left for the next start.
    }
  }
  if (oldRegistry != null &&
      oldRegistry.existsSync() &&
      !registry.existsSync()) {
    _move(oldRegistry.path, registry.path);
    report.add('moved ${oldRegistry.path}');
  }
  if (registry.existsSync()) {
    try {
      final json = jsonDecode(registry.readAsStringSync());
      var changed = false;
      if (json is Map && json['vaults'] is List) {
        for (final vault in json['vaults'] as List) {
          if (vault is! Map) continue;
          final path = vault['path'];
          // A vault that could not move is still opened where it is.
          if (path is String &&
              path.startsWith(oldVaults) &&
              (!Directory(path).existsSync() ||
                  moved.any((m) => path == m || path.startsWith('$m$s')))) {
            vault['path'] =
                '${paths.support}${s}vaults$s'
                '${path.substring(oldVaults.length)}';
            changed = true;
          }
        }
      }
      if (changed) {
        writeFileAtomicSync(registry, utf8.encode(jsonEncode(json)));
        report.add('updated app-local vault paths');
      }
    } on FormatException {
      // The app reports a broken vaults.json itself.
    }
  }
  return report;
}
