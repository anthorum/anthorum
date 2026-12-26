import 'dart:convert';
import 'dart:io';

import 'storage.dart' show writeFileAtomicSync;

/// The command-line tool travels inside the Anthorum folder
/// (docs/app-folders.md → Command line): the desktop app ships it in its
/// bundle (`cli/`, with a `VERSION` file) and copies it to `System/bin`
/// whenever the bundled version differs, so the CLI always matches the app
/// and a copy of the folder carries it. [putCliOnPath] makes `anthorum`
/// reachable from a terminal without a separate download.

/// The `cli` folder inside the running app's bundle, or null when the build
/// has none (development runs, phones).
String? bundledCliDir({String? executable, String? os}) {
  final exe = File(executable ?? Platform.resolvedExecutable);
  final platform = os ?? Platform.operatingSystem;
  final dir = switch (platform) {
    // Anthorum.app/Contents/MacOS/Anthorum → Contents/Resources/cli
    'macos' => Directory('${exe.parent.parent.path}/Resources/cli'),
    'windows' || 'linux' => Directory('${exe.parent.path}/cli'),
    _ => null,
  };
  if (dir == null || !File('${dir.path}/VERSION').existsSync()) return null;
  return dir.path;
}

/// The app version this command-line tool came with (the `VERSION` file beside
/// the program), or `development` when it runs from a checkout.
String cliVersion({String? executable}) =>
    _version(File(executable ?? Platform.resolvedExecutable).parent.path) ??
    'development';

/// What [syncBundledCli] did.
enum CliSync { upToDate, installed, failed }

/// Copies [bundled] to [bin] when their `VERSION` files differ.
///
/// The copy goes to `bin.new` first and replaces [bin] only when complete,
/// so a copy cut short never leaves a half CLI. A running `anthorum.exe`
/// can block the swap on Windows: then it fails and is tried next start.
CliSync syncBundledCli({required String bundled, required String bin}) {
  final want = _version(bundled);
  if (want == null) return CliSync.failed;
  if (_version(bin) == want) return CliSync.upToDate;
  final fresh = Directory('$bin.new');
  final old = Directory('$bin.old');
  try {
    if (fresh.existsSync()) fresh.deleteSync(recursive: true);
    _copyDir(Directory(bundled), fresh);
    if (old.existsSync()) old.deleteSync(recursive: true);
    final current = Directory(bin);
    if (current.existsSync()) current.renameSync(old.path);
    try {
      fresh.renameSync(bin);
    } on FileSystemException {
      // The old tool is better than none until the next start tries again.
      if (old.existsSync()) old.renameSync(bin);
      rethrow;
    }
    if (!Platform.isWindows) {
      for (final name in const ['anthorum', 'anthorum-engine']) {
        final file = File('$bin/$name');
        if (file.existsSync()) Process.runSync('chmod', ['755', file.path]);
      }
    }
    if (old.existsSync()) {
      try {
        old.deleteSync(recursive: true);
      } on FileSystemException {
        // A file still in use; removed on a later sync.
      }
    }
    return CliSync.installed;
  } on Object {
    return CliSync.failed;
  }
}

String? _version(String dir) {
  final file = File('$dir/VERSION');
  if (!file.existsSync()) return null;
  final value = file.readAsStringSync().trim();
  return value.isEmpty ? null : value;
}

void _copyDir(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entity in from.listSync(followLinks: false)) {
    final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final target = '${to.path}${Platform.pathSeparator}$name';
    if (entity is Directory) {
      _copyDir(entity, Directory(target));
    } else if (entity is File) {
      entity.copySync(target);
    }
  }
}

/// What [putCliOnPath] did.
enum CliPath { added, replaced, already, skipped, failed }

/// Makes `anthorum` a terminal command.
///
/// macOS and Linux: a link `~/.local/bin/anthorum` → `<bin>/anthorum`. A real
/// file there is a separate copy that would stay old, so it moves to
/// `<bin>-replaced/` first.
/// Windows: [bin] is added to the user's `Path` (no admin rights); new
/// terminals see it.
CliPath putCliOnPath({required String bin, required String home, String? os}) {
  final platform = os ?? Platform.operatingSystem;
  try {
    switch (platform) {
      case 'macos':
      case 'linux':
        return linkCli(
          target: '$bin/anthorum',
          link: '$home/.local/bin/anthorum',
          backup: '$bin-replaced',
        );
      case 'windows':
        return _addToUserPath(bin);
    }
  } on Object {
    return CliPath.failed;
  }
  return CliPath.skipped;
}

/// Points [link] at [target]. A real file there moves to the folder [backup]
/// (the newest one is kept); without [target] or for a folder nothing changes.
CliPath linkCli({
  required String target,
  required String link,
  required String backup,
}) {
  final type = FileSystemEntity.typeSync(link, followLinks: false);
  final existing = Link(link);
  if (type == FileSystemEntityType.link) {
    if (existing.targetSync() == target) return CliPath.already;
    existing.updateSync(target);
    return CliPath.added;
  }
  if (type == FileSystemEntityType.file) {
    if (!File(target).existsSync()) return CliPath.skipped;
    // Copied, then renamed over, so the command is never missing: the backup
    // can be on another disk, and a job may start it at any moment.
    Directory(backup).createSync(recursive: true);
    File(link).copySync('$backup/anthorum');
    final fresh = Link('$link.new');
    if (fresh.existsSync()) fresh.deleteSync();
    fresh.createSync(target);
    fresh.renameSync(link);
    return CliPath.replaced;
  }
  if (type != FileSystemEntityType.notFound) return CliPath.skipped;
  Directory(File(link).parent.path).createSync(recursive: true);
  existing.createSync(target);
  return CliPath.added;
}

/// The PowerShell script that adds [bin] to the user's `Path` and prints
/// `already` or `added`.
///
/// It reads and writes the registry value as it is stored: the environment
/// functions of .NET hand out `%USERPROFILE%\bin` expanded, and writing that
/// back would fix the folder for ever. `setx` would cut it at 1024 characters.
String userPathScript(String bin) {
  final folder = bin.replaceAll("'", "''");
  return r'''
$ErrorActionPreference = 'Stop'
$bin = '@BIN@'
$key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
$path = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
$parts = $path.Split(';') | ForEach-Object {
  [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLower() }
if ($parts -contains $bin.TrimEnd('\').ToLower()) { 'already'; exit }
$key.SetValue('Path', ($path.TrimEnd(';') + ';' + $bin).TrimStart(';'),
  'ExpandString')
# A change through .NET tells Explorer that the environment is new.
[Environment]::SetEnvironmentVariable('AnthorumPathChanged', '1', 'User')
[Environment]::SetEnvironmentVariable('AnthorumPathChanged', $null, 'User')
'added'
'''
      .replaceFirst('@BIN@', folder);
}

CliPath _addToUserPath(String bin) {
  final result = Process.runSync('powershell', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    userPathScript(bin),
  ]);
  if (result.exitCode != 0) return CliPath.failed;
  return '${result.stdout}'.trim() == 'already'
      ? CliPath.already
      : CliPath.added;
}

/// Linux file managers (Thunar through tumbler, Nautilus, Nemo, Caja) show
/// page 1 of a `.typ` note as its icon: a freedesktop `.thumbnailer` entry
/// that runs `anthorum-engine thumbnail` from [bin], and the `text/x-typst`
/// type for `*.typ` in case the system's shared-mime-info lacks it. Files
/// are written only when they change. Returns whether anything changed.
bool installLinuxThumbnailer({required String bin, required String dataHome}) {
  final engine = '$bin/anthorum-engine';
  var changed = false;
  changed |= _writeIfChanged(
    '$dataHome/thumbnailers/anthorum.thumbnailer',
    '[Thumbnailer Entry]\n'
        'TryExec=$engine\n'
        'Exec="$engine" thumbnail %i %o --size %s\n'
        'MimeType=text/x-typst;\n',
  );
  final mimeChanged = _writeIfChanged(
    '$dataHome/mime/packages/org.anthorum.typst.xml',
    '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">\n'
        '  <mime-type type="text/x-typst">\n'
        '    <comment>Typst note</comment>\n'
        '    <sub-class-of type="text/plain"/>\n'
        '    <glob pattern="*.typ"/>\n'
        '  </mime-type>\n'
        '</mime-info>\n',
  );
  if (mimeChanged) {
    try {
      Process.runSync('update-mime-database', ['$dataHome/mime']);
    } on ProcessException {
      // Not installed: the system's own type, if any, still applies.
    }
  }
  return changed || mimeChanged;
}

bool _writeIfChanged(String path, String content) {
  final file = File(path);
  if (file.existsSync() && file.readAsStringSync() == content) return false;
  writeFileAtomicSync(file, utf8.encode(content));
  return true;
}

/// Windows Explorer thumbnails and preview pane for `.typ` notes: copies
/// `anthorum_shell.dll` from [bin] to `<shell>\<version>\` (Explorer keeps
/// a loaded DLL locked, so `bin` must never hold the registered one) and
/// registers it for this user with `regsvr32 /s` (HKCU only, no admin).
/// Older version folders are removed once Explorer lets go of them.
/// Returns whether it registered a new copy.
bool installWindowsShell({required String bin, required String shell}) {
  final dll = File('$bin\\anthorum_shell.dll');
  final version = _version(bin);
  if (version == null || !dll.existsSync()) return false;
  final folder = Directory('$shell\\${_safeName(version)}');
  final marker = File('${folder.path}\\registered');
  var registered = false;
  if (!marker.existsSync()) {
    folder.createSync(recursive: true);
    final target = '${folder.path}\\anthorum_shell.dll';
    dll.copySync(target);
    final result = Process.runSync('regsvr32', ['/s', target]);
    if (result.exitCode != 0) return false;
    writeFileAtomicSync(marker, utf8.encode(version));
    registered = true;
  }
  for (final old in Directory(shell).listSync().whereType<Directory>()) {
    if (old.path == folder.path) continue;
    try {
      old.deleteSync(recursive: true);
    } on FileSystemException {
      // Still loaded by Explorer; removed on a later start.
    }
  }
  return registered;
}

String _safeName(String version) =>
    version.replaceAll(RegExp(r'[^A-Za-z0-9._+-]'), '_');
