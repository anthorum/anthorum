import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:flutter/foundation.dart';

import 'lab_results.dart';
import 'olt_cache.dart';
import 'olt_client.dart';

/// What the home screen knows of OpenLabTwin: the rows kept on this device and
/// how fresh they are. Switched off, it is empty and asks nothing (FZ.10).
class OltToday extends ExtensionLife {
  OltToday({OltClient? client, Future<Directory> Function()? directory})
    : _client = client ?? oltClient,
      _directory = directory ?? oltCacheDirectory {
    _client.signOuts.addListener(_drop);
    labResultsNotifier.addListener(notifyListeners);
  }

  final OltClient _client;
  final Future<Directory> Function() _directory;

  Map<String, List> cache = const {};
  Set<String> _decided = const {};
  OltCacheMeta meta = const OltCacheMeta();
  bool signedOut = false;

  DateTime? _lastSync;
  bool _loading = false;

  /// Goes up when the rows are dropped: a [load] from before shows nothing.
  int _loads = 0;
  bool _disposed = false;

  bool get _shown => !_disposed && openLabTwinOn.value;

  /// Since when the rows are old, or null when the last refresh worked.
  DateTime? get offlineSince =>
      meta.failedAt == null ? null : meta.lastSuccess ?? meta.failedAt;

  /// Off drops everything, on lets the next [load] start at once.
  @override
  void switched(bool on) {
    openLabTwinOn.value = on;
    if (on) {
      _lastSync = null;
      notifyListeners();
    } else {
      _drop();
    }
  }

  @override
  void dayShown() => unawaited(load());

  @override
  void notesChanged(VaultStorage? storage) {
    if (storage != null && openLabTwinOn.value) {
      unawaited(refreshLabResults(storage));
    } else {
      labResultsNotifier.value = const {};
    }
  }

  @override
  List<CalendarItem> events(String day) => oltCalendarOnDay(cache, day);

  @override
  String? eventText(String path, String day) {
    if (!path.startsWith('olt:')) return null;
    final item = events(day).where((e) => e.notePath == path).firstOrNull;
    return item == null
        ? path
        : '${item.title} · ${item.start ?? ''} · ${item.detail ?? ''}';
  }

  @override
  List<NoteRef> incoming(String day, {bool pending = false}) =>
      oltIncomingOnDay(cache, _decided, day, pending: pending);

  /// [Surface.todayLabRefusals]. Switched off there are no results, so
  /// nothing shows.
  @override
  List<NoteRef> taskIncoming(Iterable<TaskRef> tasks, String day) =>
      labRefusalIncoming(tasks, labResultsNotifier.value, _decided, day);

  @override
  List<NoteRef> get outsideNotes => oltEntityNotes(cache);

  /// Nothing of the lab stays in memory: switched off, or signed out.
  void _drop() {
    _lastSync = null;
    _loads++;
    cache = const {};
    _decided = const {};
    meta = const OltCacheMeta();
    signedOut = false;
    notifyListeners();
  }

  /// Shows the kept rows, then asks the server: again after 15 minutes, or
  /// after one when the last try failed.
  Future<void> load() async {
    if (!_shown || _loading) return;
    final last = _lastSync;
    if (last != null &&
        DateTime.now().difference(last) <
            Duration(minutes: meta.failedAt == null ? 15 : 1)) {
      return;
    }
    _lastSync = DateTime.now();
    _loading = true;
    final load = _loads;
    try {
      final dir = await _directory();
      final kept = await loadOltCache(dir);
      final keptDecided = await readDecidedOltIds(dir);
      final keptMeta = await loadOltCacheMeta(dir);
      final noSession = await _client.session == null;
      if (!_shown || load != _loads) return;
      _decided = keptDecided;
      _show(kept, keptMeta, noSession);
      final result = await refreshOltCache(_client, dir);
      if (!_shown || load != _loads) return;
      _show(result.cache, result.meta, result.signedOut);
    } catch (error) {
      debugPrint('OpenLabTwin rows not read: $error');
      if (!_shown || load != _loads) return;
      // The kept rows stay, marked as old.
      meta = OltCacheMeta(
        lastSuccess: meta.lastSuccess,
        failedAt: DateTime.now(),
        error: oltErrorText(error),
      );
      notifyListeners();
    } finally {
      _loading = false;
    }
  }

  void _show(Map<String, List> rows, OltCacheMeta newMeta, bool noSession) {
    cache = rows;
    meta = newMeta;
    signedOut = noSession;
    notifyListeners();
  }

  @override
  Future<void> decided(NoteRef note) async {
    if (!note.path.startsWith('olt:')) return;
    await addDecidedOltId(await _directory(), note.id);
    if (_disposed) return;
    _decided = {..._decided, note.id};
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _client.signOuts.removeListener(_drop);
    labResultsNotifier.removeListener(notifyListeners);
    openLabTwinOn.value = false;
    super.dispose();
  }
}
