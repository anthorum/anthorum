import 'dart:io';

import 'package:flutter/foundation.dart';

import '../lab_results.dart';
import '../olt/olt_cache.dart';
import '../olt/olt_client.dart';
import 'connector.dart';
import 'olt_connector.dart';

/// What the home screen knows of OpenLabTwin: the rows kept on this device and
/// how fresh they are. Switched off, it is empty and asks nothing (FZ.10).
class OltToday extends ChangeNotifier {
  OltToday({
    required this.onEntities,
    OltClient? client,
    Future<Directory> Function()? directory,
  }) : _client = client ?? oltClient,
       _directory = directory ?? oltCacheDirectory {
    _client.signOuts.addListener(_drop);
  }

  final void Function(List<ExternalEntity>) onEntities;
  final OltClient _client;
  final Future<Directory> Function() _directory;

  Map<String, List> cache = const {};
  Set<String> decided = const {};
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

  /// Follows the switch of the open vault; true when it changed. Off drops
  /// everything, on lets the next [load] start at once.
  bool follow(Set<String> enabledExtensions) {
    final on = enabledExtensions.contains('olt');
    if (on == openLabTwinOn.value) return false;
    openLabTwinOn.value = on;
    if (on) {
      _lastSync = null;
      notifyListeners();
    } else {
      _drop();
    }
    return true;
  }

  /// Nothing of the lab stays in memory: switched off, or signed out.
  void _drop() {
    _lastSync = null;
    _loads++;
    cache = const {};
    decided = const {};
    meta = const OltCacheMeta();
    signedOut = false;
    onEntities(const []);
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
      decided = keptDecided;
      await _show(kept, keptMeta, noSession);
      final result = await refreshOltCache(_client, dir);
      if (!_shown || load != _loads) return;
      await _show(result.cache, result.meta, result.signedOut);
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

  Future<void> _show(
    Map<String, List> rows,
    OltCacheMeta newMeta,
    bool noSession,
  ) async {
    cache = rows;
    meta = newMeta;
    signedOut = noSession;
    notifyListeners();
    final connector = OltConnector(() async => rows);
    await connector.refresh();
    if (_shown) onEntities(connector.entities());
  }

  void markDecided(String id) {
    decided = {...decided, id};
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _client.signOuts.removeListener(_drop);
    openLabTwinOn.value = false;
    super.dispose();
  }
}
