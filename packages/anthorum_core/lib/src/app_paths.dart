import 'dart:io';

/// Where Anthorum keeps files outside the vault, per platform convention.
///
/// - [support]: app state (keys, backups, worker state, installed workers).
///   Same folder Flutter's `getApplicationSupportDirectory` returns, so the
///   app, the CLI and the workers agree without Flutter.
/// - [cache]: rebuildable data.
/// - [logs]: log files.
///
/// Nothing else goes in the home folder. See docs/app-folders.md.
class AppPaths {
  const AppPaths({
    required this.support,
    required this.cache,
    required this.logs,
    required this.home,
    required this.separator,
  });

  final String support;
  final String cache;
  final String logs;
  final String home;
  final String separator;

  String join(String base, String child) => '$base$separator$child';

  /// `support/keys.json`: API keys mirrored for the workers (owner-only).
  String get keys => join(support, 'keys.json');

  /// `support/backups`: one folder per backup, `<what>-<stamp>`.
  String get backups => join(support, 'backups');

  /// `support/workers`: installed worker scripts and their state.
  String get workers => join(support, 'workers');

  /// `support/dev`: developer tool output (benchmarks, persona runs).
  String get dev => join(support, 'dev');

  /// `support/typst`: the CLI's Typst package copy.
  String get typst => join(support, 'typst');

  /// Null when the home folder is unknown or the platform is unsupported.
  static AppPaths? resolve({Map<String, String>? environment, String? os}) {
    final env = environment ?? Platform.environment;
    final platform = os ?? Platform.operatingSystem;
    String? nonEmpty(String key) {
      final value = env[key]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    final override = nonEmpty('ANTHORUM_APP_DIR');
    switch (platform) {
      case 'macos':
        final home = nonEmpty('HOME');
        if (home == null) return null;
        return AppPaths(
          support:
              override ?? '$home/Library/Application Support/org.anthorum.app',
          cache: '$home/Library/Caches/org.anthorum.app',
          logs: '$home/Library/Logs/Anthorum',
          home: home,
          separator: '/',
        );
      case 'windows':
        final home = nonEmpty('USERPROFILE');
        final appData = nonEmpty('APPDATA');
        final local = nonEmpty('LOCALAPPDATA');
        if (home == null || appData == null) return null;
        final localBase = '${local ?? '$home\\AppData\\Local'}\\Anthorum';
        return AppPaths(
          support: override ?? '$appData\\org.anthorum\\Anthorum',
          cache: '$localBase\\cache',
          logs: '$localBase\\logs',
          home: home,
          separator: '\\',
        );
      case 'linux':
        final home = nonEmpty('HOME');
        if (home == null) return null;
        final data = nonEmpty('XDG_DATA_HOME') ?? '$home/.local/share';
        final cache = nonEmpty('XDG_CACHE_HOME') ?? '$home/.cache';
        final state = nonEmpty('XDG_STATE_HOME') ?? '$home/.local/state';
        return AppPaths(
          support: override ?? '$data/org.anthorum.app',
          cache: '$cache/anthorum',
          logs: '$state/anthorum',
          home: home,
          separator: '/',
        );
    }
    return null;
  }

  /// [resolve] or a temp folder, for callers that must write somewhere.
  static AppPaths current() =>
      resolve() ??
      AppPaths(
        support: '${Directory.systemTemp.path}/anthorum',
        cache: '${Directory.systemTemp.path}/anthorum/cache',
        logs: '${Directory.systemTemp.path}/anthorum/logs',
        home: Directory.systemTemp.path,
        separator: Platform.pathSeparator,
      );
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
    if (paths.logs.endsWith('/Library/Logs/Anthorum'))
      for (final name in const ['cluster', 'enrich', 'indexer', 'lab'])
        LegacyMove(
          '$home/Library/Logs/tylog-$name.log',
          '${paths.logs}/$name.log',
        ),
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

void _move(String from, String to) {
  final type = FileSystemEntity.typeSync(from, followLinks: false);
  if (type == FileSystemEntityType.directory) {
    final target = Directory(to);
    if (!target.existsSync()) {
      target.parent.createSync(recursive: true);
      try {
        Directory(from).renameSync(to);
        return;
      } on FileSystemException {
        target.createSync();
      }
    }
    for (final child in Directory(from).listSync(followLinks: false)) {
      final name = child.uri.pathSegments.lastWhere((p) => p.isNotEmpty);
      _move(child.path, '$to${Platform.pathSeparator}$name');
    }
    Directory(from).deleteSync();
    return;
  }
  final target = File(to);
  if (target.existsSync()) {
    throw FileSystemException('target exists', to);
  }
  target.parent.createSync(recursive: true);
  try {
    File(from).renameSync(to);
  } on FileSystemException {
    File(from).copySync(to);
    if (File(to).lengthSync() != File(from).lengthSync()) {
      File(to).deleteSync();
      throw FileSystemException('copy size differs', to);
    }
    File(from).deleteSync();
  }
}
