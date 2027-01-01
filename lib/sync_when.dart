// Feature: p2p
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The kinds of connection a person can treat differently (DD.9).
enum SyncNet {
  wifi('Wi-Fi'),
  mobile('Mobile data'),
  roaming('Roaming');

  const SyncNet(this.label);
  final String label;
}

/// How often sync runs by itself on one kind of connection.
enum SyncPace {
  always('All the time'),
  halfHour('Every 30 minutes'),
  day('Once a day'),
  asked('Only when I ask');

  const SyncPace(this.label);
  final String label;

  bool get timed => this == halfHour || this == day;
}

/// Decides whether sync may run by itself now: for Nextcloud and for paired
/// devices, in the open box and in closed ones. Sync now always may.
///
/// Timed sync opens a window of [window] and closes it once nothing runs. The
/// windows follow the clock (:00 and :30), so that two devices which both sync
/// every 30 minutes are open for each other at the same moment. A window in
/// which nothing synced, such as with the other phone off, comes back at the
/// next half hour, also where it is once a day.
class SyncWhen extends ChangeNotifier {
  SyncWhen({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final instance = SyncWhen();

  static const channel = MethodChannel('org.anthorum.app/network');
  static const window = Duration(minutes: 5);
  static const _half = Duration(minutes: 30);

  /// Only Android says what kind of connection it has. Elsewhere the choice
  /// for Wi-Fi counts always.
  static bool get knowsNet =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final DateTime Function() _now;
  Map<SyncNet, SyncPace> _paces = const {};
  Future<void> Function(Map<SyncNet, SyncPace> paces, DateTime? lastAt)? _save;
  DateTime? Function()? _lastSynced;
  bool Function()? _busy;
  Timer? _tick;

  /// Null until Android has answered.
  SyncNet? _net;
  bool _offline = false;
  SyncPace? _paceWas;
  DateTime? _lastAt;
  DateTime? _windowEnd;
  final _allowed = <String, DateTime>{};

  SyncPace paceOf(SyncNet net) => _paces[net] ?? SyncPace.always;
  SyncNet get net => _net ?? SyncNet.wifi;
  SyncPace get pace => paceOf(net);

  /// The kind of connection is known, or does not matter.
  bool get known => _free || _net != null || !knowsNet;

  /// Nothing is limited anywhere: sync is as it always was.
  bool get _free => SyncNet.values.every((n) => paceOf(n) == SyncPace.always);

  /// Sync may run by itself now, in every box.
  bool get open {
    if (_free) return true;
    if (!known) return false;
    // Without a network nothing costs data, and Bluetooth still connects.
    return _offline || pace == SyncPace.always || _windowEnd != null;
  }

  /// Box [vaultId] has to wait with a sync nobody asked for.
  bool holds(String? vaultId) => !open && !_allowed.containsKey(vaultId);

  /// A person asked for a sync of [vaultId], or connects a device to it: it may
  /// run for [time], and until what then runs has ended.
  void allow(String vaultId, [Duration time = window]) {
    final until = _now().add(time);
    if (_allowed[vaultId]?.isAfter(until) ?? false) return;
    _allowed[vaultId] = until;
    notifyListeners();
  }

  /// [lastSynced]: when any box last synced. [busy]: whether one syncs now.
  void start({
    required Map<String, String> paces,
    DateTime? lastAt,
    Future<void> Function(Map<SyncNet, SyncPace> paces, DateTime? lastAt)? save,
    DateTime? Function()? lastSynced,
    bool Function()? busy,
  }) {
    _paces = {
      for (final net in SyncNet.values)
        net: SyncPace.values.asNameMap()[paces[net.name]] ?? SyncPace.always,
    };
    _lastAt = lastAt;
    _save = save;
    _lastSynced = lastSynced;
    _busy = busy;
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => look());
    look();
  }

  /// Follows the connection of this phone.
  Future<void> follow() async {
    if (!knowsNet) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _heard(call.arguments as String?);
    });
    String? said;
    try {
      said = await channel
          .invokeMethod<String>('now')
          .timeout(const Duration(seconds: 5));
    } on Exception {
      // It stays unknown, and a limited sync waits.
    }
    if (said != null) _heard(said);
  }

  void stop() {
    _tick?.cancel();
    _tick = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  Future<void> choose(SyncNet net, SyncPace pace) async {
    final next = {..._paces, net: pace};
    await _save?.call(next, _lastAt);
    _paces = next;
    look();
    notifyListeners();
  }

  void _heard(String? said) {
    _offline = said == 'none';
    // Away from every network the last kind stays: a short gap must not start
    // the times anew.
    _net = SyncNet.values.asNameMap()[said] ?? _net ?? SyncNet.wifi;
    look();
    notifyListeners();
  }

  /// Opens and closes the window; called every 20 seconds.
  @visibleForTesting
  void look() {
    final before = (open, _windowEnd, _allowed.length);
    final now = _now();
    final busy = _busy?.call() ?? false;
    _allowed.removeWhere((_, until) => !until.isAfter(now) && !busy);
    if (_net != null || !knowsNet) {
      if (pace != _paceWas) {
        _windowEnd = null;
        // It was in sync until now: the first time is the next one.
        if (_paceWas == SyncPace.always) {
          _lastAt = _lastSynced?.call() ?? now;
          _keep();
        }
        _paceWas = pace;
      }
      if (!pace.timed) {
        _windowEnd = null;
      } else if (_windowEnd case final end?) {
        if (!end.isAfter(now) && !busy) _windowEnd = null;
      } else if (!_offline && _due(now)) {
        _lastAt = now;
        _windowEnd = now.add(window);
        _keep();
      }
    }
    if (before != (open, _windowEnd, _allowed.length)) notifyListeners();
  }

  void _keep() => unawaited(
    (_save?.call(_paces, _lastAt) ?? Future.value()).catchError((Object error) {
      debugPrint('The time of the last sync was not kept: $error');
    }),
  );

  /// The last window synced something.
  bool get _worked {
    final last = _lastAt;
    final synced = _lastSynced?.call();
    return last != null && synced != null && !synced.isBefore(last);
  }

  bool _due(DateTime now) {
    final last = _lastAt;
    // Never yet, or the clock was set back.
    if (last == null || last.isAfter(now)) return true;
    return !now.isBefore(_next(last));
  }

  DateTime _next(DateTime last) {
    final local = last.toLocal();
    if (pace == SyncPace.day && _worked) {
      return DateTime(local.year, local.month, local.day + 1);
    }
    final half = _half.inMilliseconds;
    return DateTime.fromMillisecondsSinceEpoch(
      (last.millisecondsSinceEpoch ~/ half + 1) * half,
    );
  }

  /// One line on what sync waits for, or null while it runs by itself.
  String? get waits {
    if (open) return null;
    final last = _lastAt;
    if (pace.timed && last != null) {
      final next = _next(last);
      if (next.day != _now().day) return 'Next sync tomorrow';
      final minute = '${next.minute}'.padLeft(2, '0');
      return 'Next sync at ${'${next.hour}'.padLeft(2, '0')}:$minute';
    }
    if (!knowsNet) return 'Syncs when you ask';
    return paceOf(SyncNet.wifi) == SyncPace.asked
        ? 'Syncs when you ask'
        : net == SyncNet.roaming
        ? 'Waits: this phone is roaming'
        : 'Waits for Wi-Fi';
  }

  /// The choices in one line, for the row that opens them.
  String get summary {
    final nets = knowsNet ? SyncNet.values : const [SyncNet.wifi];
    if (nets.every((n) => paceOf(n) == paceOf(nets.first))) {
      return paceOf(nets.first).label;
    }
    return [
      for (final n in nets) '${n.label}: ${paceOf(n).label.toLowerCase()}',
    ].join(' · ').replaceAll('when i ask', 'when I ask');
  }
}
