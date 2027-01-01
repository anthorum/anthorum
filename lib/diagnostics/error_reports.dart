// Feature: vaults
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_core/anthorum_core.dart' show AppPaths;
import 'package:anthorum_core/storage.dart' show writeFileAtomic;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../play_build.dart';
import 'report_queue.dart';
import 'report_text.dart';
import 'trail.dart';

/// Where reports go: the link of a folder that only takes files. Only our own
/// builds have it (a build secret), so a build from the source never asks and
/// never sends.
const _link = String.fromEnvironment('ANTHORUM_REPORTS_LINK');

/// Error reports of a test version. Nothing is kept or sent before the person
/// agreed, and "off" deletes what still waits.
///
/// A report is put together from known parts (docs/dev/error-reports.md): the
/// kind of an error and its place in our code, the last screens and buttons as
/// names from the code, versions and numbers. No text of an error, a page, a
/// file or a button is ever part of it.
class ErrorReports extends ChangeNotifier with WidgetsBindingObserver {
  ErrorReports({this.link = _link, this._client, this._deviceId});

  static ErrorReports instance = ErrorReports(
    deviceId: () => AppPaths.resolve()?.cliDeviceId,
  );

  /// The same trouble goes out this often a day; the rest is only counted.
  static const samePerDay = 3;
  static const mostPerDay = 60;

  /// The app did not answer for this long: a freeze. Longer than [_asleep] the
  /// computer slept.
  static const freeze = Duration(seconds: 2);
  static const _asleep = Duration(minutes: 2);

  /// Today's page that takes longer than this to open is reported.
  static const slowStart = Duration(seconds: 8);

  final String link;
  final HttpClient Function()? _client;

  /// The file with this computer's id, outside the folder that people copy or
  /// sync; null on a phone.
  final String? Function()? _deviceId;
  final trail = Trail();

  /// Counts of the open vault, such as `{'pages': 300}`: numbers only.
  Map<String, int> Function()? vaultNumbers;

  /// What the system knows about the device and the ends of the app. The
  /// platform's own code sits behind them (lib/diagnostics/exits.dart).
  Future<Map<String, Object?>> Function()? device;
  Future<List<Map<String, Object?>>> Function(DateTime since)? exits;

  late final _to = ReportFolder.parse(link);
  final _loaded = Completer<void>();
  final _early = <(String, Object, StackTrace?)>[];
  final _numbers = <String, int>{};
  Map<String, Object?> _device = const {};
  ReportQueue? _queue;
  Directory? _folder;
  String _version = '';
  bool? _agreed;
  String _code = '';
  DateTime? _lastSent;
  String _day = '';
  Map<String, int> _today = {}, _before = {};
  Timer? _watch, _soon, _marking;
  final _signals = <StreamSubscription<ProcessSignal>>[];
  Future<void> _tail = Future<void>.value();
  bool _front = true, _watching = false;

  /// This build can send reports at all.
  bool get available => _to != null;

  static const _background = 'background.jsonl';

  /// Android's background sync runs without the app: what may be reported of
  /// its [error] is kept for the next start. Only when the person agreed; no
  /// text of the error, only its kind and its place in our code.
  static Future<void> keepForNextStart(
    Directory support,
    Object error,
    StackTrace stack,
  ) async {
    // No network is normal.
    if (error is SocketException || error is TimeoutException) return;
    try {
      final folder = '${support.path}/error_reports';
      final state = File('$folder/state.json');
      if (!await state.exists() ||
          (jsonDecode(await state.readAsString()) as Map)['agreed'] != true) {
        return;
      }
      final file = File('$folder/$_background');
      if (await file.exists() && await file.length() > 16 * 1024) return;
      final said = describeError(error);
      final clean = cleanStack(stack);
      final line = jsonEncode({
        'at': DateTime.now().millisecondsSinceEpoch,
        'type': said.type,
        'value': said.value,
        'frames': clean.frames,
        'build_id': ?clean.buildId,
      });
      await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (failure, stack) {
      unawaited(AppLog.instance?.record(_own, failure, stack));
    }
  }

  Future<void> _reportBackground() async {
    final file = File('${_folder!.path}/$_background');
    try {
      if (!await file.exists()) return;
      final lines = await file.readAsLines();
      await file.delete();
      for (final line in lines) {
        final kept = jsonDecode(line) as Map;
        _report(
          kind: doing('background sync'),
          type: kept['type'] as String,
          value: kept['value'] as String,
          level: 'error',
          at: kept['at'] as int,
          frames: (kept['frames'] as List).cast(),
          extra: {'build_id': ?kept['build_id']},
          trail: const [],
        );
      }
    } catch (failure, stack) {
      _failed(failure, stack);
    }
  }

  /// The one question was not answered yet.
  bool get shouldAsk =>
      _queue != null && _loaded.isCompleted && _agreed == null;

  /// The person agreed.
  bool get on => available && _agreed == true;

  /// Tells whose report it is, such as `K7M-4QD`; empty until "Agree".
  String get code => _code;

  /// When the last report reached us; null when none did.
  DateTime? get lastSent => _lastSent;

  /// Done once the answer of an earlier start is read.
  Future<void> get ready => available ? _loaded.future : Future<void>.value();

  File get _state => File('${_folder!.path}/state.json');
  File get _running => File('${_folder!.path}/running.json');

  /// Reads the answer from [support] and, when it was yes, begins.
  Future<void> start(Future<Directory> support, Future<String> version) async {
    if (!available) return;
    AppLog.listener = error;
    try {
      final all = Directory('${(await support).path}/error_reports');
      final id = await _readDeviceId();
      _folder = id == null ? all : Directory('${all.path}/$id');
      _queue = ReportQueue(
        Directory('${_folder!.path}/waiting'),
        _to!,
        client: _client,
      );
      _version = await version;
      if (await _state.exists()) {
        final state = jsonDecode(await _state.readAsString()) as Map;
        _agreed = state['agreed'] as bool?;
        _code = state['code'] as String? ?? '';
        _lastSent = DateTime.tryParse(state['lastSent'] as String? ?? '');
        _day = state['day'] as String? ?? '';
        _today = (state['today'] as Map? ?? {}).cast();
      }
      if (id != null) await _dropOthers(all, id);
    } catch (failure, stack) {
      // Not readable: it asks again, which is better than sending unasked.
      _failed(failure, stack);
    }
    _loaded.complete();
    if (_queue == null) return;
    if (on) await _begin();
    _early.clear();
    notifyListeners();
  }

  /// The id that the command line made or will use. A name of its own for each
  /// computer: an answer that came with a copied or synced folder is not
  /// this one's.
  Future<String?> _readDeviceId() async {
    final path = _deviceId?.call();
    if (path == null) return null;
    final file = File(path);
    if (await file.exists()) {
      final id = (await file.readAsString()).trim();
      if (id.isNotEmpty) return id;
    }
    final random = Random.secure();
    final id =
        'cli-${[for (var i = 0; i < 12; i++) random.nextInt(16).toRadixString(16)].join()}';
    await file.parent.create(recursive: true);
    await writeFileAtomic(file, utf8.encode(id));
    return id;
  }

  /// Deletes what came from another computer. Its answer stays: in a synced
  /// folder it would be asked again and again.
  Future<void> _dropOthers(Directory all, String id) async {
    if (!await all.exists()) return;
    await for (final entry in all.list(followLinks: false)) {
      final name = entry.uri.pathSegments.lastWhere((p) => p.isNotEmpty);
      if (name == id) continue;
      if (entry is Directory && name != 'waiting') {
        final waiting = Directory('${entry.path}/waiting');
        final running = File('${entry.path}/running.json');
        if (await waiting.exists()) await waiting.delete(recursive: true);
        if (await running.exists()) await running.delete();
      } else {
        // From before each computer had a folder: nobody knows whose.
        await entry.delete(recursive: true);
      }
    }
  }

  Future<void> answer(bool agreed) async {
    if (_queue == null) return;
    _agreed = agreed;
    if (agreed && _code.isEmpty) _code = newCode();
    notifyListeners();
    if (agreed) {
      await _saveState();
      await _begin();
    } else {
      _stop();
      _today = {};
      _before = {};
      // After a write that was under way, or its file would stay.
      await (_tail = _tail.then((_) async {
        try {
          await _queue?.clear();
          if (await _running.exists()) await _running.delete();
          final kept = File('${_folder!.path}/$_background');
          if (await kept.exists()) await kept.delete();
        } catch (failure, stack) {
          _failed(failure, stack);
        }
      }));
      await _saveState();
    }
  }

  /// Six signs that can't be mistaken for each other on the phone.
  @visibleForTesting
  static String newCode([Random? random]) {
    const signs = '23456789ABCDEFGHJKMNPQRSTVWXYZ';
    final from = random ?? Random.secure();
    final all = [for (var i = 0; i < 6; i++) signs[from.nextInt(signs.length)]];
    return '${all.take(3).join()}-${all.skip(3).join()}';
  }

  Future<void> _begin() async {
    if (_watching) return;
    _watching = true;
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    _watchFreezes();
    _watchSignals();
    try {
      _device = await device?.call() ?? const {};
    } catch (failure, stack) {
      _failed(failure, stack);
    }
    await _lookBack();
    await _reportBackground();
    for (final (source, thrown, stack) in _early) {
      error(source, thrown, stack);
    }
    _mark();
    _daily();
    _sendSoon();
  }

  void _stop() {
    if (!_watching) return;
    _watching = false;
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    _watch?.cancel();
    _soon?.cancel();
    _marking?.cancel();
    unawaited(_dropSignals());
    trail.clear();
    _numbers.clear();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  static const _own = 'error reports';

  /// Trouble in here goes to the log on the device only: a report about it
  /// would make the next one.
  void _failed(Object failure, StackTrace stack) =>
      unawaited(AppLog.instance?.record(_own, failure, stack));

  // What is collected -------------------------------------------------------

  /// Every error that the app log gets.
  void error(String source, Object thrown, StackTrace? stack) {
    if (!available || source == _own) return;
    if (!_loaded.isCompleted) {
      if (_early.length < 20) _early.add((source, thrown, stack));
      return;
    }
    if (!on) return;
    // No network is normal: a number of the day, not a report.
    if (thrown is SocketException || thrown is TimeoutException) {
      _count('offline');
      return;
    }
    final said = describeError(thrown);
    final clean = cleanStack(stack);
    final uncaught = const {'flutter', 'platform'}.contains(source);
    _report(
      kind: uncaught ? 'uncaught' : doing(source),
      type: said.type,
      value: said.value,
      level: uncaught ? 'fatal' : 'error',
      frames: clean.frames,
      extra: {'build_id': ?clean.buildId},
    );
  }

  /// One of the marks of the start (diagnostics/startup_trace.dart).
  void started(String mark, int ms, [Map<String, Object?> extra = const {}]) {
    if (mark == 'sync-done') _count(extra['ok'] == true ? 'syncs' : 'no_syncs');
    if (_numbers.containsKey('start_$mark')) return;
    if (_numbers.length < 40) _numbers['start_$mark'] = ms;
    // From the vault's opening: before it, a first start waits for the person.
    final waited = ms - (_numbers['start_open-start'] ?? ms);
    if (mark == 'today-readable' && waited > slowStart.inMilliseconds) {
      _report(kind: 'slow', type: 'SlowStart', value: '', level: 'warning');
    }
  }

  /// Ends the process as the signal would have done; a test has its own.
  @visibleForTesting
  void Function(ProcessSignal) endBy = (signal) => Process.killPid(pid, signal);

  /// A log-out or shutdown can end the app without an exit request. Windows
  /// sends no such signal to an app with a window.
  void _watchSignals() {
    if (!Platform.isLinux && !Platform.isMacOS) return;
    for (final signal in const [ProcessSignal.sigterm, ProcessSignal.sigint]) {
      _signals.add(
        signal.watch().listen((_) async {
          await closed();
          // Without a listener the signal ends the process again.
          await _dropSignals();
          endBy(signal);
        }),
      );
    }
  }

  Future<void> _dropSignals() async {
    final all = [..._signals];
    _signals.clear();
    for (final signal in all) {
      await signal.cancel();
    }
  }

  /// The app was asked to quit and does. A slow disk holds it up for a second
  /// at most.
  Future<void> closed() async {
    _front = false;
    _marking?.cancel();
    if (_folder == null) return;
    // After a write that is under way, or its file would stay.
    _tail = _tail.then((_) async {
      try {
        if (await _running.exists()) await _running.delete();
      } catch (failure, stack) {
        _failed(failure, stack);
      }
    });
    // The counts since the last report, such as tries without a network.
    if (on) unawaited(_saveState());
    await _tail.timeout(const Duration(seconds: 1), onTimeout: () {});
  }

  void _count(String what) {
    if (on) _today['n_$what'] = (_today['n_$what'] ?? 0) + 1;
  }

  void _pointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      try {
        if (trail.pressed(event.position, event.viewId)) _markSoon();
      } catch (failure, stack) {
        // A trail must never stop a touch.
        _failed(failure, stack);
      }
    }
  }

  void _watchFreezes() {
    _watch?.cancel();
    final since = Stopwatch()..start();
    _watch = Timer.periodic(const Duration(seconds: 1), (_) {
      final gap = since.elapsed - const Duration(seconds: 1);
      since.reset();
      if (_front && gap > freeze && gap < _asleep) froze(gap);
    });
  }

  @visibleForTesting
  void froze(Duration gap) {
    _count('freezes');
    // In steps, so that the same freeze is not another one each time.
    final about = gap.inSeconds < 5
        ? '2 to 5 s'
        : gap.inSeconds < 15
        ? '5 to 15 s'
        : 'over 15 s';
    _report(
      kind: 'freeze',
      type: 'Freeze',
      value: about,
      level: 'warning',
      extra: {'frozen_ms': gap.inMilliseconds},
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final front =
        state == AppLifecycleState.resumed ||
        // A computer's window without the focus still works.
        state == AppLifecycleState.inactive;
    if (front == _front) return;
    _front = front;
    trail.add('app', front ? 'to the front' : 'to the back');
    if (front) {
      _watchFreezes();
      _mark();
      _daily();
      _sendSoon();
    } else {
      _watch?.cancel();
      // A phone ends an app in the back whenever it likes.
      unawaited(Platform.isAndroid || Platform.isIOS ? closed() : _saveState());
    }
  }

  // The end of the last start -----------------------------------------------

  void _markSoon() {
    if (_marking?.isActive ?? false) return;
    _marking = Timer(const Duration(seconds: 2), _mark);
  }

  /// Leaves the trail on the disk: an app that crashes can't do it any more.
  void _mark() {
    if (!on || !_front) return;
    final text = jsonEncode({
      'at': DateTime.now().millisecondsSinceEpoch,
      'version': _version,
      'trail': trail.steps,
    });
    _tail = _tail.then((_) async {
      if (!on || !_front) return;
      try {
        await writeFileAtomic(_running, utf8.encode(text));
      } catch (failure, stack) {
        _failed(failure, stack);
      }
    });
  }

  Future<void> _lookBack() async {
    Map? last;
    try {
      if (await _running.exists()) {
        last = jsonDecode(await _running.readAsString()) as Map;
        await _running.delete();
      }
    } catch (failure, stack) {
      _failed(failure, stack);
    }
    final since = _lookedAt;
    _lookedAt = DateTime.now();
    var ends = const <Map<String, Object?>>[];
    try {
      ends = await exits?.call(since) ?? const [];
    } catch (failure, stack) {
      _failed(failure, stack);
    }
    final steps = (last?['trail'] as List? ?? const []).cast<String>().toList();
    for (final end in ends) {
      _report(
        kind: 'ended',
        type: '${end['type'] ?? 'Ended'}',
        value: '${end['value'] ?? ''}',
        level: 'fatal',
        at: end['at'] as int?,
        frames: (end['frames'] as List? ?? const []).cast(),
        extra: (end['extra'] as Map? ?? const {}).cast(),
        trail: end == ends.last ? steps : const [],
        version: end['version'] as String? ?? last?['version'] as String?,
      );
    }
    // Android says itself why an app ended; elsewhere only the mark is left.
    if (ends.isEmpty && last != null && !Platform.isAndroid) {
      _report(
        kind: 'ended',
        type: 'EndedWithoutClosing',
        value: '',
        // It can also be a power cut.
        level: 'warning',
        at: last['at'] as int?,
        trail: steps,
        version: last['version'] as String?,
      );
    }
    await _saveState();
  }

  DateTime get _lookedAt =>
      DateTime.fromMillisecondsSinceEpoch(_today['looked_at'] ?? _firstLook);
  set _lookedAt(DateTime at) => _today['looked_at'] = at.millisecondsSinceEpoch;
  // Ends from before the person agreed are not ours to report.
  final _firstLook = DateTime.now().millisecondsSinceEpoch;

  // The report --------------------------------------------------------------

  void _newDay() {
    final day = DateTime.now().toIso8601String().substring(0, 10);
    if (day == _day) return;
    _day = day;
    _before = {
      for (final MapEntry(:key, :value) in _today.entries)
        if (key.startsWith('n_')) key.substring(2): value,
    };
    _today = {
      for (final kept in const ['looked_at']) kept: ?_today[kept],
    };
  }

  /// Once a day: that it works, and yesterday's numbers.
  void _daily() {
    _newDay();
    if (_today.containsKey('daily')) return;
    _today['daily'] = 1;
    _report(
      kind: 'daily',
      type: 'Daily',
      value: '',
      level: 'info',
      extra: _before,
    );
  }

  void _report({
    required String kind,
    required String type,
    required String value,
    required String level,
    List<String> frames = const [],
    Map<String, Object?> extra = const {},
    List<String>? trail,
    int? at,
    String? version,
  }) {
    if (!on) return;
    _newDay();
    final same = 's_$kind/$type/${frames.firstOrNull}';
    final times = _today[same] = (_today[same] ?? 0) + 1;
    if (times > samePerDay) return;
    if ((_today['sent'] ?? 0) >= mostPerDay) return;
    _today['sent'] = (_today['sent'] ?? 0) + 1;
    Map<String, int> vault;
    try {
      vault = vaultNumbers?.call() ?? const {};
    } catch (failure, stack) {
      _failed(failure, stack);
      vault = const {};
    }
    final time = DateTime.fromMillisecondsSinceEpoch(
      at ?? DateTime.now().millisecondsSinceEpoch,
    ).toUtc();
    final report = <String, Object?>{
      'time': time.toIso8601String(),
      'tester': _code,
      'version': version ?? _version,
      'build': playBuild ? 'play' : 'direct',
      'kind': kind,
      'level': level,
      'type': type,
      if (value.isNotEmpty) 'value': value,
      'system': Platform.operatingSystem,
      'system_version': '${_device['sdk'] ?? Platform.operatingSystemVersion}',
      for (final key in const ['maker', 'model', 'lowRam']) key: ?_device[key],
      'numbers': {
        'processors': Platform.numberOfProcessors,
        'memory_mb': ProcessInfo.currentRss >> 20,
        'most_memory_mb': ProcessInfo.maxRss >> 20,
        for (final key in const ['free', 'total'])
          if (_device[key] case final int bytes) '${key}_mb': bytes >> 20,
        ..._numbers,
        for (final MapEntry(:key, :value) in vault.entries) 'vault_$key': value,
      },
      if (extra.isNotEmpty) 'extra': extra,
      if (frames.isNotEmpty) 'stack': frames,
      'trail': trail ?? this.trail.steps,
    };
    final random = Random.secure();
    // tool/error_reports.py reads and clears files with such names.
    final name =
        '${time.toIso8601String().substring(0, 19).replaceAll(':', '')}'
        '-$_code-${[for (var i = 0; i < 8; i++) random.nextInt(16).toRadixString(16)].join()}.json';
    _tail = _tail.then((_) async {
      if (!on) return;
      try {
        await _queue!.add(name, report);
      } catch (failure, stack) {
        _failed(failure, stack);
      }
    });
    _sendSoon();
  }

  void _sendSoon() {
    if (_soon?.isActive ?? false) return;
    _soon = Timer(const Duration(seconds: 5), () => unawaited(sendNow()));
  }

  /// Sends what waits, without the short pause that gathers several.
  @visibleForTesting
  Future<void> sendNow() async {
    await _tail;
    if (!on) return;
    final sent = await _queue!.send(allowed: () => on);
    if (sent == 0) return;
    _lastSent = DateTime.now();
    await _saveState();
    notifyListeners();
  }

  Future<void> _saveState() => _tail = _tail.then((_) async {
    try {
      await _folder!.create(recursive: true);
      await writeFileAtomic(
        _state,
        utf8.encode(
          jsonEncode({
            'agreed': _agreed,
            'code': _code,
            'lastSent': _lastSent?.toIso8601String(),
            'day': _day,
            'today': _today,
          }),
        ),
      );
    } catch (failure, stack) {
      _failed(failure, stack);
    }
  });
}
