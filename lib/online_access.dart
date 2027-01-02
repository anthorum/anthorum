// Feature: mcp
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show AppPaths;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:flutter/foundation.dart';

import 'vault_registry.dart';

enum OnlineState { off, starting, allow, open, error }

/// Why the box is not online, by the word the command says.
enum OnlineProblem {
  noTailscale('no-tailscale'),
  tailscaleOff('tailscale-off'),
  noKey('no-key'),
  busy('busy'),
  failed('failed');

  const OnlineProblem(this.code);
  final String code;
}

/// Runs `anthorum mcp <box> --http --funnel` while the person has Online
/// access on, so that Claude and ChatGPT on the web reach that one box. The
/// command ends when its stdin closes, so also when the app is gone.
///
/// A key goes only to the page that asked for it: it is never kept here,
/// logged or part of an error.
class OnlineAccess extends ChangeNotifier {
  OnlineAccess({
    this.start = Process.start,
    this.timer = Timer.new,
    this._command,
  });

  /// The app's own; null where there is no Online access. It runs nothing
  /// before [follow].
  static final OnlineAccess? instance = Platform.isMacOS
      ? OnlineAccess()
      : null;

  final Future<Process> Function(String command, List<String> arguments) start;
  final Timer Function(Duration wait, void Function() then) timer;

  String? _command;
  String get _cli => _command ??= '${AppPaths.current().bin}/anthorum';

  VaultRegistry? _registry;
  Process? _door;
  Timer? _retry;
  int _failures = 0;
  bool _closed = false;

  /// What an older process still says counts for nothing.
  int _turn = 0;

  /// One process at a time: a start waits for the end of the one before.
  Future<void> _last = Future.value();

  OnlineState get state => _state;
  OnlineState _state = OnlineState.off;

  OnlineProblem? get problem => _problem;
  OnlineProblem? _problem;

  /// The address while open, or the page where Tailscale asks for a yes.
  String? get url => _url;
  String? _url;

  /// A key is being made or the choice saved.
  bool get busy => _busy;
  bool _busy = false;

  /// The box that is online, and the one open in the app.
  VaultEntry? get box => _entry(_registry?.onlineBox);
  VaultEntry? get active => _entry(_registry?.activeId);

  VaultEntry? _entry(String? id) =>
      _registry?.entries.where((entry) => entry.id == id).firstOrNull;

  bool hasKey(VaultEntry box) =>
      _registry?.onlineKeys.contains(box.id) ?? false;

  /// Takes the choice from [registry]: opens again what was left on.
  void follow(VaultRegistry registry) {
    if (identical(registry, _registry)) return;
    _registry?.onOnlineGone = null;
    _registry = registry..onOnlineGone = _restart;
    _restart();
  }

  /// Puts [box] online in place of any other. Its first key goes to [onKey].
  Future<void> turnOn(VaultEntry box, ValueChanged<String> onKey) =>
      _whileBusy(() async {
        if (!hasKey(box)) await _makeKey(box, onKey);
        await _registry!.setOnline(box.id);
        _restart();
      });

  Future<void> turnOff() => _whileBusy(() {
    final saved = _registry!.setOnline(null);
    _restart();
    return saved;
  });

  /// Ends the key of [box], and every sign-in made with it, for a new one.
  Future<void> newKey(VaultEntry box, ValueChanged<String> onKey) =>
      _whileBusy(() async {
        await _makeKey(box, onKey);
        // An open door reads the new key by itself.
        if (this.box?.id == box.id && _state == OnlineState.error) _restart();
      });

  /// Ends the process for good: the app quits.
  Future<void> close() async {
    _closed = true;
    if (_registry == null) return;
    _restart();
    await _last;
  }

  Future<void> _whileBusy(Future<void> Function() work) async {
    if (_busy) return;
    _busy = true;
    _tell();
    try {
      await work();
    } finally {
      _busy = false;
      _tell();
    }
  }

  Future<void> _makeKey(VaultEntry box, ValueChanged<String> onKey) async {
    final process = await start(_cli, ['mcp', box.path, '--new-key']);
    _closeStdin(process);
    unawaited(process.stderr.drain<void>());
    final limit = timer(const Duration(seconds: 30), process.kill);
    final String key;
    try {
      // A wrong byte must not end in an error: it would quote the key.
      final said = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final code = await process.exitCode;
      key = code == 0 ? (await said).trim() : '';
    } finally {
      limit.cancel();
    }
    if (key.isEmpty || key.contains(RegExp(r'\s'))) {
      throw StateError('The command made no key');
    }
    onKey(key);
    await _registry!.addOnlineKey(box.id);
  }

  /// Ends what runs, then opens the chosen box, if any. [again]: a try after
  /// a failure, which stays on the page until the box is open.
  void _restart({bool again = false}) {
    final turn = ++_turn;
    _retry?.cancel();
    final path = _closed ? null : box?.path;
    if (!again) {
      _failures = 0;
      _show(path == null ? OnlineState.off : OnlineState.starting);
    }
    _last = _last.then((_) async {
      await _end();
      if (path != null && turn == _turn) await _open(path, turn);
    });
  }

  Future<void> _open(String path, int turn) async {
    try {
      final door = _door = await start(_cli, [
        'mcp',
        path,
        '--http',
        '--funnel',
      ]);
      unawaited(door.stderr.drain<void>());
      door.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
            if (turn == _turn) _hear(line);
          });
      unawaited(door.exitCode.then((_) => _ended(turn)));
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('online access', error, stack));
      _ended(turn);
    }
  }

  void _hear(String line) {
    final Object? said;
    try {
      said = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (said is! Map) return;
    final link = switch (said['url']) {
      final String url when Uri.tryParse(url)?.scheme == 'https' => url,
      _ => null,
    };
    final code = said['code'];
    switch (said['state']) {
      case 'error':
        _show(
          OnlineState.error,
          problem: OnlineProblem.values.firstWhere(
            (problem) => problem.code == code,
            orElse: () => OnlineProblem.failed,
          ),
        );
      // Its last lines can come after its end.
      case 'allow' when link != null && _door != null:
        _show(OnlineState.allow, url: link);
      case 'open' when link != null && _door != null:
        _failures = 0;
        _show(OnlineState.open, url: link);
    }
  }

  /// The process is gone although the box should be online.
  void _ended(int turn) {
    if (turn != _turn) return;
    _door = null;
    // Tailscale can give its link and not wait for the yes.
    if (_state != OnlineState.allow) {
      _show(OnlineState.error, problem: _problem ?? OnlineProblem.failed);
    }
    _retry = timer(
      _failures++ == 0
          ? const Duration(seconds: 30)
          : const Duration(minutes: 2),
      () => _restart(again: true),
    );
  }

  Future<void> _end() async {
    final door = _door;
    _door = null;
    if (door == null) return;
    _closeStdin(door);
    final kill = timer(
      const Duration(seconds: 5),
      () => door.kill(ProcessSignal.sigkill),
    );
    await door.exitCode;
    kill.cancel();
  }

  /// A process that is already gone has nothing to close.
  void _closeStdin(Process process) =>
      unawaited(process.stdin.close().then((_) {}, onError: (_) {}));

  void _show(OnlineState state, {String? url, OnlineProblem? problem}) {
    _state = state;
    _url = url;
    _problem = problem;
    _tell();
  }

  void _tell() {
    if (!_closed) notifyListeners();
  }
}
