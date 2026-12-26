import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Anthorum's own Typst engine (`anthorum-engine`, Rust, `packages/anthorum_engine`):
/// compile errors, completion, hover, definitions and PDF export for any
/// Typst file, built on the official Typst crates.
abstract interface class TypstEngine {
  /// Sends one request (`{"op": ...}`) and returns its result.
  Future<Object?> request(Map<String, Object?> request);

  Future<void> close();
}

/// Talks to a `anthorum-engine` process over JSON lines.
class TypstEngineProcess implements TypstEngine {
  TypstEngineProcess(this._process, {this.timeout = answerTimeout}) {
    _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_reply, onError: (_) => _failAll(), onDone: _failAll);
    _process.stderr.drain<void>();
    // Writing to an engine that just died is reported by [_failAll].
    unawaited(_process.stdin.done.then<void>((_) {}, onError: (_) {}));
  }

  /// Long enough for a first compile that downloads packages.
  static const answerTimeout = Duration(minutes: 2);

  /// A request without an answer for this long fails. The engine is kept: a
  /// slow page may still finish, and the next requests are answered then.
  final Duration timeout;

  final Process _process;
  final _pending = <int, Completer<Object?>>{};
  var _next = 0;
  var _stopped = false;

  /// Starts the engine for [root], or returns null when it is not installed.
  ///
  /// Looks at `ANTHORUM_ENGINE`, then beside the running `tylog` executable,
  /// then on the `PATH`. [offline]: packages only from the vault's
  /// `_system/packages` and local package folders, never downloaded.
  static Future<TypstEngineProcess?> start(
    String root, {
    bool offline = false,
  }) async {
    final name = Platform.isWindows ? 'anthorum-engine.exe' : 'anthorum-engine';
    final candidates = [
      ?Platform.environment['ANTHORUM_ENGINE'],
      '${File(Platform.resolvedExecutable).parent.path}/$name',
      name,
    ];
    for (final executable in candidates) {
      if (executable.contains('/') && !File(executable).existsSync()) {
        continue;
      }
      try {
        final process = await Process.start(executable, [
          '--root',
          root,
          if (offline) '--offline',
        ]);
        return TypstEngineProcess(process);
      } on ProcessException {
        continue;
      }
    }
    return null;
  }

  @override
  Future<Object?> request(Map<String, Object?> request) {
    if (_stopped) return Future.error(StateError('anthorum-engine stopped'));
    final id = ++_next;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _process.stdin.writeln(jsonEncode({...request, 'id': id}));
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw StateError(
          'anthorum-engine gave no answer for ${timeout.inSeconds} seconds',
        );
      },
    );
  }

  void _reply(String line) {
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (message is! Map) return;
    final completer = _pending.remove(message['id']);
    if (completer == null) return;
    if (message.containsKey('error')) {
      completer.completeError(StateError('${message['error']}'));
    } else {
      completer.complete(message['result']);
    }
  }

  void _failAll() {
    _stopped = true;
    for (final completer in _pending.values) {
      completer.completeError(StateError('anthorum-engine stopped'));
    }
    _pending.clear();
  }

  @override
  Future<void> close() async {
    await _process.stdin.close();
    _process.kill();
  }
}
