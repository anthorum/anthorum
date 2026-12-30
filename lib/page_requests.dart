// Feature: pages
// Carries out the renames and joins that the command line asks for
// (`anthorum rename-page`, `join-pages`), one at a time, oldest first.

import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';

/// What the open vault does for a request.
typedef PageRequestHost = ({
  /// False once another vault is open: nothing more is started.
  bool Function() current,
  Future<void> Function() refresh,
  VaultIndex? Function() index,

  /// Whether this person may only read the vault.
  Future<bool> Function() readOnly,
  Future<PageAnswer> Function(String path, String title) rename,
  Future<void> Function(String keep, String remove) join,
});

class PageRequests {
  PageRequests(this.root, this._host);

  final Directory root;
  final PageRequestHost _host;
  StreamSubscription<FileSystemEvent>? _watched;
  bool _closed = false;
  bool _opening = true;

  /// One at a time, also across a vault that is closed and opened again.
  static Future<void> _tail = Future.value();

  Directory get _folder => Directory('${root.path}/$pageRequestsDir');

  /// Carries out what waits; with [watch] also what arrives from now on.
  void start({required bool watch}) {
    if (watch) {
      try {
        _folder.createSync(recursive: true);
        _watched = _folder.watch().listen((event) {
          final path = event is FileSystemMoveEvent
              ? event.destination ?? event.path
              : event.path;
          if (path.endsWith('.json')) unawaited(run());
        }, onError: (Object _) {});
      } on FileSystemException catch (error, stack) {
        _record(error, stack);
      }
    }
    unawaited(run());
  }

  void close() {
    _closed = true;
    unawaited(_watched?.cancel());
    _watched = null;
  }

  Future<void> run() => _tail = _tail.then((_) => _run()).catchError(_record);

  void _record(Object error, [StackTrace? stack]) =>
      unawaited(AppLog.instance?.record('page-requests', error, stack));

  bool get _stopped => _closed || !_host.current();

  Future<void> _run() async {
    if (_stopped || !await _folder.exists()) return;
    // A claim from before the vault was opened: that app stopped mid-way.
    final left = _opening;
    _opening = false;
    final old = DateTime.now().subtract(const Duration(days: 1));
    final waiting = <File>[];
    await for (final entry in _folder.list()) {
      if (entry is! File) continue;
      if (entry.path.endsWith('.json') ||
          left && entry.path.endsWith('.running')) {
        waiting.add(entry);
      } else if (entry.path.endsWith('.done') &&
          (await entry.lastModified()).isBefore(old)) {
        await entry.delete();
      }
    }
    for (final file in waiting..sort((a, b) => a.path.compareTo(b.path))) {
      if (_stopped) return;
      final stem = file.path.substring(0, file.path.lastIndexOf('.'));
      final File claim;
      try {
        claim = await file.rename('$stem.running');
      } on FileSystemException {
        continue; // Taken back by the command.
      }
      PageAnswer answer;
      try {
        answer = await _carryOut(PageRequest.parse(await claim.readAsString()));
      } on StateError catch (refusal) {
        answer = (ok: false, message: refusal.message, path: null);
      } catch (error, stack) {
        _record(error, stack);
        final message = errorText(error, doing: 'change the pages');
        answer = (ok: false, message: message, path: null);
      }
      try {
        await writePageAnswer(File('$stem.done'), answer);
        await claim.delete();
      } on FileSystemException catch (error, stack) {
        _record(error, stack);
      }
    }
  }

  Future<PageAnswer> _carryOut(PageRequest request) async {
    if (await _host.readOnly()) {
      throw StateError('You can only read this vault.');
    }
    await _host.refresh();
    final notes = _host.index()?.notes;
    if (notes == null) throw StateError('The page index is not ready.');

    // Where the page with [id] is now.
    Future<NoteRef> page(String id, String path) async {
      final found = notes.where((note) => note.id == id).toList();
      if (found.length > 1) throw StateError('Two pages have the id $id.');
      final file = File('${root.path}/$path');
      if (await file.exists() &&
          scanNote(path, await file.readAsString()).id != id) {
        throw StateError('The page at $path has another id by now.');
      }
      if (found.isEmpty) throw StateError('The page $path is not there.');
      return found.single;
    }

    final first = await page(request.id, request.path);
    if (request.title case final title?) {
      // Already so, for example when the app stopped before it could answer.
      if (first.title == title.trim()) {
        return (ok: true, message: 'Renamed', path: first.path);
      }
      return _host.rename(first.path, title);
    }
    final other = await page(request.removeId!, request.removePath!);
    await _host.join(first.path, other.path);
    return (ok: true, message: 'Joined', path: first.path);
  }
}
