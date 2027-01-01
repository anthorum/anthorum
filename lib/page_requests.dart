// Feature: pages
// Carries out the renames and joins that the command line asks for
// (`anthorum rename-page`, `join-pages`), one at a time, oldest first.

import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'vault.dart' show pageStem;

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
  PageRequests(this.root, this._host, {this._watchFolder});

  final Directory root;
  final PageRequestHost _host;

  /// Instead of the system's watching, in a test.
  final Stream<FileSystemEvent> Function(Directory folder)? _watchFolder;
  StreamSubscription<FileSystemEvent>? _watched;
  bool _closed = false;
  bool _opening = true;
  Timer? _again;

  /// How long after the watching ended it starts again; longer each time.
  @visibleForTesting
  static Duration firstPause = const Duration(seconds: 1);
  late Duration _pause = firstPause;

  /// One at a time, also across a vault that is closed and opened again.
  static Future<void> _tail = Future.value();

  Directory get _folder => Directory('${root.path}/$pageRequestsDir');

  /// Carries out what waits; with [watch] also what arrives from now on.
  void start({required bool watch}) {
    if (watch) _watch();
    unawaited(run());
  }

  void _watch() {
    try {
      _folder.createSync(recursive: true);
      _watched = (_watchFolder?.call(_folder) ?? _folder.watch()).listen(
        (event) {
          _pause = firstPause;
          final path = event is FileSystemMoveEvent
              ? event.destination ?? event.path
              : event.path;
          if (path.endsWith('.json')) unawaited(run());
        },
        onError: (Object error, StackTrace stack) {
          _record(error, stack);
          _watchAgain();
        },
        // The folder was deleted.
        onDone: _watchAgain,
        cancelOnError: true,
      );
    } on FileSystemException catch (error, stack) {
      _record(error, stack);
      _watchAgain();
    }
  }

  /// Also carries out what arrived while nothing watched.
  void _watchAgain() {
    _again?.cancel();
    // Not in a vault that is gone: that would make its folder anew.
    if (_closed || !root.existsSync()) return;
    _again = Timer(_pause, () {
      if (!root.existsSync()) return;
      start(watch: true);
    });
    if (_pause < const Duration(minutes: 1)) _pause *= 2;
  }

  void close() {
    _closed = true;
    _again?.cancel();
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
    // A refusal nobody waited for (`--later`) is read by the next command.
    final old = DateTime.now().subtract(const Duration(days: 30));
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
      PageRequest? request;
      String? logged;
      StackTrace? trace;
      try {
        request = PageRequest.parse(await claim.readAsString());
        answer = await _carryOut(request);
      } on StateError catch (refusal) {
        answer = (ok: false, message: refusal.message, path: null);
      } catch (error, stack) {
        // The raw error can hold a page's path: a report takes only its type.
        AppLog.tell('page-requests', error, stack);
        logged = '${error.runtimeType}';
        trace = stack;
        final message = errorText(error, doing: 'change the pages');
        answer = (ok: false, message: message, path: null);
      }
      if (!answer.ok) {
        // The vault was left meanwhile: its next opening takes up the claim.
        if (_stopped) return;
        final what = switch (request) {
          null => 'read a page request',
          PageRequest(:final path, :final title?) => 'rename $path to "$title"',
          PageRequest(:final path, :final removePath) =>
            'join $removePath into $path',
        };
        final message = 'Could not $what: ${answer.message}';
        // The app log goes into the diagnostics a person sends: no names there.
        final kind = switch (request) {
          null => 'read a page request',
          PageRequest(title: _?) => 'rename a page',
          _ => 'join two pages',
        };
        final line =
            'Could not $kind: ${logged ?? _nameless(answer.message, request)}';
        logged == null
            ? _record(line)
            // Told above.
            : unawaited(AppLog.instance?.write('page-requests', line, trace));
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

  /// [said] without what names a page.
  String _nameless(String said, PageRequest? request) {
    final names = {
      ?request?.path,
      ?request?.removePath,
      ?request?.id,
      ?request?.removeId,
      ?request?.title,
      for (final note in _host.index()?.notes ?? const <NoteRef>[]) ...[
        note.path,
        pageStem(note.path),
        note.title,
      ],
    }.where((name) => name.isNotEmpty && said.contains(name)).toList();
    names.sort((a, b) => b.length.compareTo(a.length));
    return names.fold(
      said,
      (text, name) =>
          text.replaceAll(RegExp('(?<!\\w)${RegExp.escape(name)}(?!\\w)'), '…'),
    );
  }

  /// The host works on the vault that is open now, whichever that is.
  void _stillHere() {
    if (_stopped) throw StateError('The box was closed');
  }

  Future<PageAnswer> _carryOut(PageRequest request) async {
    if (await _host.readOnly()) {
      throw StateError('You can only read this box.');
    }
    await _host.refresh();
    _stillHere();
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
      _stillHere();
      return _host.rename(first.path, title);
    }
    // Joined already, but the app stopped before it could answer.
    if (!notes.any((note) => note.id == request.removeId) &&
        (await loadRedirects(LocalVaultStorage(root)))[request.removeId] ==
            first.id) {
      return (ok: true, message: 'Joined', path: first.path);
    }
    final other = await page(request.removeId!, request.removePath!);
    _stillHere();
    await _host.join(first.path, other.path);
    return (ok: true, message: 'Joined', path: first.path);
  }
}
