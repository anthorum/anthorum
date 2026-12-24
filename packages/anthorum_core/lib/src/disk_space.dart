// What fills a folder on disk: a [SizeTree] in bytes with trash, caches and
// build files flagged. It only reads names and sizes; nothing is opened,
// changed or deleted. Research: docs/research/2026-12-24-disk-space-checker.md
import 'dart:convert';
import 'dart:io';

import 'size_tree.dart';

/// One entry of a folder, as a [DiskLister] gives it. Links are left out.
typedef DiskEntry = ({String name, bool isDirectory, int size});

/// The entries of the folder at [path] (`''` is the root), or null when it
/// cannot be read.
typedef DiskLister = List<DiskEntry>? Function(String path);

/// Files and folders kept one by one per folder; the others are one `rest`.
const _keptPerFolder = 100;

/// Nodes a scan returns at most, so the tree stays quick to send and draw.
const diskSpaceMaxNodes = 20000;

/// Files at least this large are measured with `du`: a disk image can say it
/// is far larger than the room it takes.
const _checkSparseFrom = 256 << 20;

typedef DiskFlag = ({String flag, String why});

const _python = (flag: 'cache', why: 'Python makes it again when it runs');

/// Folders whose name alone says what they are.
const _folders = <String, DiskFlag>{
  '__pycache__': _python,
  '.mypy_cache': _python,
  '.pytest_cache': _python,
  '.ruff_cache': _python,
  '.ipynb_checkpoints': (
    flag: 'cache',
    why: 'Older automatic copies of Jupyter notebooks',
  ),
  '.tox': (flag: 'build', why: 'Test environments; tox makes them again'),
  '.nox': (flag: 'build', why: 'Test environments; nox makes them again'),
  '.dart_tool': (
    flag: 'build',
    why: 'Dart and Flutter make it again (flutter pub get)',
  ),
  '.pub-cache': (
    flag: 'cache',
    why: 'Dart packages; downloaded again when a project needs them',
  ),
  '.gradle': (flag: 'cache', why: 'Gradle downloads or builds it again'),
  '.npm': (flag: 'cache', why: 'Node packages; downloaded again'),
  '.turbo': (flag: 'cache', why: 'Turborepo makes it again'),
  '.parcel-cache': (flag: 'cache', why: 'Parcel makes it again'),
  'node_modules': (flag: 'build', why: 'Installed again with npm install'),
  '.terraform': (flag: 'build', why: 'Downloaded again with terraform init'),
  '.cache': (
    flag: 'cache',
    why: 'Programs fill it again; downloaded AI models can be in it',
  ),
  'DerivedData': (flag: 'build', why: 'Xcode makes it again'),
  '.Trash': (flag: 'trash', why: 'Already in the Trash'),
  '.Trashes': (flag: 'trash', why: 'Already in the Trash'),
  r'$RECYCLE.BIN': (flag: 'trash', why: 'Already in the Recycle Bin'),
};

/// Folders known by the end of their path.
const _paths = <String, DiskFlag>{
  'Library/Caches': (flag: 'cache', why: 'Programs fill it again'),
  'Library/Logs': (flag: 'cache', why: 'Old log files of programs'),
  'CoreSimulator/Caches': (
    flag: 'cache',
    why: 'Xcode simulators fill it again',
  ),
  'Xcode/iOS DeviceSupport': (
    flag: 'cache',
    why: 'Copied again when an iPhone or iPad is connected',
  ),
  '.local/share/Trash': (flag: 'trash', why: 'Already in the Trash'),
  '.cargo/registry': (
    flag: 'cache',
    why: 'Rust packages; downloaded again when a project needs them',
  ),
  '.cargo/git': (
    flag: 'cache',
    why: 'Rust packages; downloaded again when a project needs them',
  ),
  'go/pkg/mod': (flag: 'cache', why: 'Go packages; downloaded again'),
  'AppData/Local/Temp': (flag: 'cache', why: 'Temporary files of programs'),
};

/// Folders with a name that could be anybody's: they count only beside one of
/// these files. A marker starting with `*` is a file ending.
const _besideMarker = <String, Map<String, String>>{
  'build': {
    'pubspec.yaml': 'Flutter builds it again',
    'build.gradle': 'Gradle builds it again',
    'build.gradle.kts': 'Gradle builds it again',
    'CMakeLists.txt': 'CMake builds it again',
    'pyproject.toml': 'Python builds it again',
    'setup.py': 'Python builds it again',
    'package.json': 'The project builds it again',
  },
  'target': {
    'Cargo.toml': 'Rust builds it again (cargo build)',
    'pom.xml': 'Maven builds it again',
    'build.sbt': 'sbt builds it again',
  },
  'dist': {
    'package.json': 'The project builds it again',
    'pyproject.toml': 'Python builds it again',
    'setup.py': 'Python builds it again',
  },
  'Pods': {'Podfile': 'Installed again with pod install'},
  '.build': {'Package.swift': 'Swift builds it again'},
  '.next': {'package.json': 'Next.js builds it again'},
  // The app's own folder on a phone.
  'cache': {'app_flutter': 'The app fills it again'},
  'code_cache': {'app_flutter': 'The app fills it again'},
  'obj': {'*.csproj': '.NET builds it again'},
  'bin': {'*.csproj': '.NET builds it again'},
};

const _files = <String, DiskFlag>{
  '.DS_Store': (flag: 'trash', why: 'Finder view settings; made again'),
  'Thumbs.db': (flag: 'trash', why: 'Windows thumbnails; made again'),
};

const _endings = <String, DiskFlag>{
  '.tmp': (flag: 'trash', why: 'A temporary file left behind'),
  '.crdownload': (flag: 'trash', why: 'A download that did not finish'),
  '.part': (flag: 'trash', why: 'A download that did not finish'),
  '.pyc': _python,
};

const _installers = {'.dmg', '.pkg', '.msi', '.exe', '.deb', '.apk'};

/// What the entry [name] in the folder [parent] is, or null when it is
/// nothing special. [siblings] are the names beside it, [inside] the names in
/// it when it is a folder.
DiskFlag? diskFlag(
  String parent,
  String name, {
  required bool isDirectory,
  Set<String> siblings = const {},
  Set<String> inside = const {},
}) {
  if (!isDirectory) {
    if (_files[name] case final flag?) return flag;
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return null;
    final ending = name.substring(dot).toLowerCase();
    if (_installers.contains(ending) &&
        (parent == 'Downloads' || parent.endsWith('/Downloads'))) {
      return (
        flag: 'trash',
        why: 'A downloaded installer; needed only to install again',
      );
    }
    return _endings[ending];
  }
  if (_folders[name] case final flag?) return flag;
  final path = parent.isEmpty ? name : '$parent/$name';
  for (final entry in _paths.entries) {
    if (path == entry.key || path.endsWith('/${entry.key}')) return entry.value;
  }
  for (final marker in (_besideMarker[name] ?? const {}).entries) {
    final found = marker.key.startsWith('*')
        ? siblings.any((s) => s.endsWith(marker.key.substring(1)))
        : siblings.contains(marker.key);
    if (found) return (flag: 'build', why: marker.value);
  }
  if (inside.contains('pyvenv.cfg')) {
    return (
      flag: 'build',
      why: 'A Python environment; made again from the list of packages',
    );
  }
  // https://bford.info/cachedir/: cargo, pytest, uv, restic and others.
  if (inside.contains('CACHEDIR.TAG')) {
    return (
      flag: 'cache',
      why: 'The program that made it marked it as a cache (CACHEDIR.TAG)',
    );
  }
  return null;
}

/// A scan: the [tree], how many [files] were counted and how many folders
/// could not be read ([unread]).
typedef DiskScan = ({SizeTree tree, int files, int unread});

/// Builds the tree of the folder [title] from [list]. [rootPath] is where it
/// lies on disk, so a scan that starts inside `Library` still knows its
/// `Caches`. [onProgress] gets the number of files counted so far.
DiskScan buildDiskTree(
  String title,
  DiskLister list, {
  String rootPath = '',
  void Function(int files)? onProgress,
  int maxNodes = diskSpaceMaxNodes,
}) {
  var files = 0, unread = 0;
  final base = rootPath.replaceAll(r'\', '/');

  SizeNode folder(
    String path,
    String name,
    Set<String> siblings, {
    required bool inFlagged,
  }) {
    final entries = list(path);
    if (entries == null) {
      unread++;
      return SizeNode(name, 'folder', 0, why: 'Could not be read');
    }
    final names = {for (final e in entries) e.name};
    final slash = path.lastIndexOf('/');
    final parent = [
      if (base.isNotEmpty) base,
      if (slash > 0) path.substring(0, slash),
    ].join('/');
    final flag = path.isEmpty || inFlagged
        ? null
        : diskFlag(
            parent,
            name,
            isDirectory: true,
            siblings: siblings,
            inside: names,
          );
    final flagged = inFlagged || flag != null;
    final here = [if (base.isNotEmpty) base, if (path.isNotEmpty) path];
    final children = <SizeNode>[];
    var size = 0;
    for (final e in entries) {
      final SizeNode child;
      if (e.isDirectory) {
        child = folder(
          path.isEmpty ? e.name : '$path/${e.name}',
          e.name,
          names,
          inFlagged: flagged,
        );
      } else {
        if (++files % 2000 == 0) onProgress?.call(files);
        final own = flagged
            ? null
            : diskFlag(here.join('/'), e.name, isDirectory: false);
        child = SizeNode(
          e.name,
          'file',
          e.size,
          flag: own?.flag,
          why: own?.why,
        );
      }
      size += child.size;
      children.add(child);
    }
    children.sort(_largestFirst);
    return SizeNode(
      name,
      'folder',
      size,
      flag: flag?.flag,
      why: flag?.why,
      children: _keep(children, (i, _) => i < _keptPerFolder),
    );
  }

  final root = folder('', title, const {}, inFlagged: false);
  return (
    tree: SizeTree(title, 'bytes', _bounded(root, maxNodes)),
    files: files,
    unread: unread,
  );
}

int _largestFirst(SizeNode a, SizeNode b) =>
    a.size != b.size ? b.size.compareTo(a.size) : a.name.compareTo(b.name);

/// [children] (largest first) that pass [test] or are flagged themselves or
/// below; the others summed in one `rest` node.
List<SizeNode> _keep(
  List<SizeNode> children,
  bool Function(int index, SizeNode child) test,
) {
  final kept = <SizeNode>[];
  var restSize = 0, restCount = 0;
  for (final (i, child) in children.indexed) {
    if (child.kind == 'rest') {
      restSize += child.size;
      restCount += int.parse(child.name.split(' ').first);
    } else if (test(i, child)) {
      kept.add(child);
    } else {
      restSize += child.size;
      restCount++;
    }
  }
  if (restCount > 0) kept.add(SizeNode('$restCount more', 'rest', restSize));
  return kept;
}

int _count(SizeNode node) =>
    node.children.fold(1, (sum, child) => sum + _count(child));

/// [root] with small things summed until at most [maxNodes] nodes are left.
SizeNode _bounded(SizeNode root, int maxNodes) {
  if (_count(root) <= maxNodes) return root;
  SizeNode cut(SizeNode node, int least) => SizeNode(
    node.name,
    node.kind,
    node.size,
    flag: node.flag,
    why: node.why,
    children: [
      for (final c in _keep(node.children, (_, c) => c.size >= least))
        c.children.isEmpty ? c : cut(c, least),
    ],
  );
  var least = root.size ~/ 1000000 + 1;
  while (true) {
    final smaller = cut(root, least);
    // Nothing larger than the root is left to cut at that point.
    if (_count(smaller) <= maxNodes || least > root.size) return smaller;
    least *= 2;
  }
}

/// Folders of the system that show other folders again or hold no files.
const _notFolders = {
  '/proc',
  '/sys',
  '/dev',
  '/run',
  '/Volumes',
  '/System/Volumes',
};

/// Reads the folder [root] on this computer. Links are not followed, so
/// nothing outside it is counted. Synchronous: call it in an isolate.
DiskScan scanDiskSpace(
  String root, {
  void Function(int files)? onProgress,
  int maxNodes = diskSpaceMaxNodes,
}) {
  final top = Directory(
    root,
  ).absolute.path.replaceFirst(RegExp(r'(?<=.)[/\\]+$'), '');
  if (!Directory(top).existsSync()) {
    throw FileSystemException('Not a folder', top);
  }
  final prefix = top.endsWith(Platform.pathSeparator)
      ? top
      : '$top${Platform.pathSeparator}';
  final name = top.split(RegExp(r'[/\\]')).last;
  return buildDiskTree(
    name.isEmpty ? top : name,
    (path) {
      final folder = path.isEmpty ? top : '$prefix$path';
      if (path.isNotEmpty && _notFolders.contains(folder)) return const [];
      try {
        final entries = <DiskEntry>[];
        for (final e in Directory(folder).listSync(followLinks: false)) {
          final name = e.path.split(Platform.pathSeparator).last;
          if (e is Directory) {
            entries.add((name: name, isDirectory: true, size: 0));
          } else if (e is File) {
            entries.add((name: name, isDirectory: false, size: _sizeOf(e)));
          }
        }
        return entries;
      } on FileSystemException {
        return null;
      }
    },
    rootPath: top,
    onProgress: onProgress,
    maxNodes: maxNodes,
  );
}

int _sizeOf(File file) {
  final int size;
  try {
    size = file.lengthSync();
  } on FileSystemException {
    return 0; // It went away while we read, or it is not ours to look at.
  }
  if (size < _checkSparseFrom || Platform.isWindows || Platform.isIOS) {
    return size;
  }
  try {
    final du = Process.runSync('du', ['-k', file.path]);
    final used = int.tryParse('${du.stdout}'.split(RegExp(r'\s')).first);
    return used == null || used * 1024 > size ? size : used * 1024;
  } on ProcessException {
    return size;
  }
}

/// Free and total bytes of the disk that holds [path]; null where the system
/// does not say (Windows, iOS).
Future<({int free, int total})?> diskFree(String path) async {
  if (Platform.isWindows || Platform.isIOS) return null;
  try {
    // -k last: on Android the later of the two sets the size of a block.
    final df = await Process.run('df', ['-Pk', path]);
    return df.exitCode == 0 ? parseDf('${df.stdout}') : null;
  } on ProcessException {
    return null;
  }
}

/// Reads the answer of `df -Pk`: a head line with the size of a block, then
/// name, blocks, used, free.
({int free, int total})? parseDf(String text) {
  final match = RegExp(
    r'\s(\d+)\s+(\d+)\s+(\d+)\s+\d+%',
  ).firstMatch(const LineSplitter().convert(text).skip(1).join(' '));
  if (match == null) return null;
  final block = text.split('\n').first.contains('512-blocks') ? 512 : 1024;
  return (
    free: int.parse(match.group(3)!) * block,
    total: int.parse(match.group(1)!) * block,
  );
}

/// The entries of [files] (paths with `/`, below one root) folder by folder,
/// for a storage that is not a plain folder on this computer.
DiskLister listerOf(Iterable<({String path, int size})> files) {
  final folders = <String, Map<String, DiskEntry>>{'': {}};
  for (final f in files) {
    final parts = f.path.split('/');
    var parent = '';
    for (final (i, name) in parts.indexed) {
      final last = i == parts.length - 1;
      (folders[parent] ??= {}).putIfAbsent(
        name,
        () => (name: name, isDirectory: !last, size: last ? f.size : 0),
      );
      parent = parent.isEmpty ? name : '$parent/$name';
    }
  }
  return (path) => folders[path]?.values.toList();
}

/// [bytes] in words a person reads: `14 GB`, `3.8 GB`, `512 KB`. Counts in
/// thousands, as Finder and phones do.
String sizeInWords(int bytes) {
  const units = ['bytes', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble(), unit = 0;
  while (value >= 999.5 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final digits = unit == 0 || value >= 9.95 ? 0 : 1;
  final number = value.toStringAsFixed(digits);
  return '${number.endsWith('.0') ? number.substring(0, number.length - 2) : number} '
      '${units[unit]}';
}

/// [scan] as text: the largest things, then what is flagged, [limit] each.
String diskSpaceText(
  DiskScan scan, {
  int limit = 20,
  ({int free, int total})? disk,
}) {
  final tree = scan.tree, flagged = tree.flagged;
  String row(int size, String text) => '${sizeInWords(size).padLeft(9)}  $text';
  final byFlag = <String, int>{};
  for (final f in flagged) {
    byFlag[f.node.flag!] = (byFlag[f.node.flag!] ?? 0) + f.node.size;
  }
  return [
    '${tree.title}: ${sizeInWords(tree.root.size)} in ${scan.files} files',
    if (disk != null)
      'Free on this disk: ${sizeInWords(disk.free)} of '
          '${sizeInWords(disk.total)}',
    if (scan.unread > 0) '${scan.unread} folders could not be read',
    '',
    'Largest',
    for (final c in tree.root.children.take(limit))
      row(c.size, c.kind == 'folder' ? '${c.name}/' : c.name),
    '',
    if (flagged.isEmpty)
      'No trash, caches or build files found'
    else ...[
      'Trash, caches and build files (nothing was deleted): '
          '${[for (final e in byFlag.entries) '${e.key} ${sizeInWords(e.value)}'].join(', ')}',
      for (final f in flagged.take(limit))
        row(
          f.node.size,
          '${f.node.flag!.padRight(6)} ${f.path}: ${f.node.why}',
        ),
      if (flagged.length > limit) '${flagged.length - limit} more',
    ],
  ].join('\n');
}
