import 'dart:async';
import 'dart:io';

/// Watches a local vault folder for notes that other tools create, edit,
/// move or delete while the app runs (agents writing work logs, the
/// screenshot pipeline, Finder), and reports the changed vault paths in
/// debounced batches.
///
/// macOS and Windows watch the root recursively. Linux's inotify has no
/// recursive mode, so each folder gets its own watch and new folders are
/// added as they appear; a vault with more than [maxLinuxDirectories]
/// folders stops adding watches (focus rescans still cover the rest).
///
/// Only `.typ` files and folders count, outside dot folders (`.tylog`,
/// `.git`) and `_system/`, which the app's own index and caches write to:
/// otherwise every scan would trigger the next one.
class VaultWatcher {
  VaultWatcher._(this.root, this._onChanges, this.debounce);

  /// Starts watching [root]; null when the platform or folder can't be
  /// watched (Android uses its resume refresh instead).
  static VaultWatcher? start(
    Directory root,
    FutureOr<void> Function(Set<String> paths) onChanges, {
    Duration debounce = const Duration(milliseconds: 1500),
    bool? recursive,
  }) {
    final bool canRecurse;
    if (recursive != null) {
      canRecurse = recursive;
    } else if (Platform.isMacOS || Platform.isWindows) {
      canRecurse = true;
    } else if (Platform.isLinux) {
      canRecurse = false;
    } else {
      return null;
    }
    if (!root.existsSync()) return null;
    final watcher = VaultWatcher._(root.absolute, onChanges, debounce);
    try {
      if (canRecurse) {
        watcher._watch(watcher.root, recursive: true);
      } else {
        watcher._watchTree(watcher.root);
      }
    } on FileSystemException {
      watcher.close();
      return null;
    }
    return watcher;
  }

  static const maxLinuxDirectories = 4000;

  final Directory root;
  final FutureOr<void> Function(Set<String> paths) _onChanges;
  final Duration debounce;
  final Map<String, StreamSubscription<FileSystemEvent>> _subscriptions = {};
  final Set<String> _pending = {};
  Timer? _timer;
  bool _closed = false;
  Future<void>? _delivering;

  /// Folders under watch (tests).
  int get watchedDirectories => _subscriptions.length;

  void _watch(Directory directory, {required bool recursive}) {
    if (_closed || _subscriptions.containsKey(directory.path)) return;
    if (!recursive && _subscriptions.length >= maxLinuxDirectories) return;
    _subscriptions[directory.path] = directory
        .watch(recursive: recursive)
        .listen(
          (event) => _onEvent(event, recursive: recursive),
          onError: (Object _) {
            // A folder deleted under the watch ends its stream; the parent's
            // delete event already reported it.
            _subscriptions.remove(directory.path)?.cancel();
          },
          cancelOnError: true,
        );
  }

  void _watchTree(Directory directory) {
    _watch(directory, recursive: false);
    for (final entity in directory.listSync(followLinks: false)) {
      if (entity is Directory && relative(entity.path) != null) {
        _watchTree(entity);
      }
    }
  }

  void _onEvent(FileSystemEvent event, {required bool recursive}) {
    if (_closed) return;
    final paths = [
      event.path,
      if (event is FileSystemMoveEvent && event.destination != null)
        event.destination!,
    ];
    for (final path in paths) {
      final vaultPath = relative(path);
      if (vaultPath == null) continue;
      final isTyp = vaultPath.endsWith('.typ');
      if (!isTyp && !event.isDirectory) continue;
      _pending.add(vaultPath);
      if (!recursive && event.isDirectory) {
        if (event.type == FileSystemEvent.delete) {
          _subscriptions.remove(path)?.cancel();
        } else if (Directory(path).existsSync()) {
          try {
            _watchTree(Directory(path));
          } on FileSystemException {
            // Gone again before we got to it; the event is still reported.
          }
        }
      }
    }
    if (_pending.isEmpty) return;
    _timer?.cancel();
    _timer = Timer(debounce, _deliver);
  }

  void _deliver() {
    if (_closed || _pending.isEmpty) return;
    // One batch at a time: changes that land while a rescan runs make the
    // next batch instead of a second overlapping rescan.
    if (_delivering != null) {
      _timer = Timer(debounce, _deliver);
      return;
    }
    final batch = {..._pending};
    _pending.clear();
    _delivering = Future<void>(
      () => _onChanges(batch),
    ).catchError((Object _) {}).whenComplete(() => _delivering = null);
  }

  /// [path] as a `/`-separated vault path, or null when it is outside the
  /// vault or in a folder the watcher ignores.
  String? relative(String path) {
    final base = root.path;
    if (!path.startsWith(base) || path.length <= base.length + 1) return null;
    final rel = path.substring(base.length + 1).replaceAll(r'\', '/');
    final parts = rel.split('/');
    if (parts.first == '_system') return null;
    if (parts.any((part) => part.startsWith('.'))) return null;
    return rel;
  }

  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    final subscriptions = _subscriptions.values.toList();
    _subscriptions.clear();
    await Future.wait([for (final sub in subscriptions) sub.cancel()]);
  }
}
