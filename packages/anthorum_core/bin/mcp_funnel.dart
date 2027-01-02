// Feature: mcp

// `anthorum mcp <vault> --http --funnel`: the online door with its tunnel,
// Tailscale Funnel. The tunnel is a child of this program and never a setting
// of Tailscale (`--bg`), so both end together. The app reads what happens from
// stdout, one JSON object a line.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'mcp.dart' show checkMcpVault;
import 'mcp_http.dart';

/// The Tailscale program: `ANTHORUM_TAILSCALE` (tests), a place where its
/// installers put it, or the one on the PATH.
String tailscaleProgram(
  Map<String, String> environment, {
  bool Function(String path)? exists,
}) {
  final named = environment['ANTHORUM_TAILSCALE'];
  if (named != null && named.isNotEmpty) return named;
  return const [
    '/usr/local/bin/tailscale',
    '/opt/homebrew/bin/tailscale',
    '/Applications/Tailscale.app/Contents/MacOS/Tailscale',
  ].firstWhere(
    exists ?? (path) => File(path).existsSync(),
    orElse: () => 'tailscale',
  );
}

/// Opens the door to the vault at [root] and its tunnel, until stdin closes, a
/// signal comes or the tunnel ends. Returns the exit code.
Future<int> serveFunnel(
  Directory root, {
  required DoorKeys keys,
  int port = 0,
}) {
  final funnel = _Funnel(root, keys, port);
  final code = Completer<int>();
  // An error nobody caught would end this program and leave the tunnel open.
  runZonedGuarded(() async => code.complete(await funnel.run()), (error, _) {
    stderr.writeln('anthorum mcp: ${error.runtimeType}');
    funnel.stop();
  });
  return code.future;
}

class _Problem implements Exception {
  const _Problem(this.code, this.message);

  final String code;
  final String message;
}

class _Funnel {
  _Funnel(this.root, this.keys, this.port);

  final Directory root;
  final DoorKeys keys;
  final int port;

  final _stop = Completer<void>();
  Process? _child;
  var _opened = false, _busy = false;
  String? _asked;
  var _last = '';

  void stop([Object? _, Object? _]) {
    if (!_stop.isCompleted) _stop.complete();
  }

  void _say(Map<String, String> state) => stdout.writeln(jsonEncode(state));

  Future<int> run() async {
    // A reader that is gone is a stop too, not an error that ends the program.
    unawaited(stdout.done.then(stop, onError: stop));
    unawaited(stderr.done.then(stop, onError: stop));
    final ears = <StreamSubscription<Object?>>[
      stdin.listen((_) {}, onDone: stop, onError: stop),
      for (final signal in [
        ProcessSignal.sigint,
        if (!Platform.isWindows) ...[
          ProcessSignal.sigterm,
          ProcessSignal.sighup,
        ],
      ])
        signal.watch().listen(stop),
    ];
    _Problem? problem;
    try {
      _say({'state': 'starting'});
      await _open();
    } on _Problem catch (found) {
      problem = found;
    } catch (error) {
      stderr.writeln('anthorum mcp: ${error.runtimeType}');
      problem = const _Problem('failed', 'The online door could not open.');
    }
    final stopped = _stop.isCompleted;
    if (problem != null && !stopped) {
      _say({
        'state': 'error',
        'code': problem.code,
        'message': problem.message,
      });
    }
    for (final ear in ears) {
      await ear.cancel();
    }
    return problem == null || stopped ? 0 : 1;
  }

  /// Ends when the tunnel has to: everything is closed then.
  Future<void> _open() async {
    McpHttp? door;
    try {
      try {
        await checkMcpVault(root);
      } on StateError {
        throw const _Problem('failed', 'This folder is not an Anthorum box.');
      }
      if (keys.keyHash == null) {
        throw const _Problem('no-key', 'There is no door key yet. Make one.');
      }
      final program = tailscaleProgram(Platform.environment);
      final publicUrl = await _publicUrl(program);
      if (_stop.isCompleted) return;
      try {
        door = await McpHttp.start(
          root,
          keys: keys,
          publicUrl: publicUrl,
          port: port,
        );
      } on SocketException {
        throw const _Problem(
          'failed',
          'Another program on this computer uses the port of the door.',
        );
      }
      unawaited(door.done.then(stop));
      if (_stop.isCompleted) return;
      final child = await _start(program, [
        'funnel',
        '--yes',
        '--https=443',
        'http://127.0.0.1:${door.port}',
      ]);
      final read = Future.wait([
        for (final output in [child.stdout, child.stderr])
          output
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .forEach((line) => _line(line, publicUrl)),
      ]);
      await Future.any([child.exitCode, _stop.future]);
      if (_stop.isCompleted) return;
      // Its last words say why it ended.
      await Future.any<void>([
        read,
        _stop.future,
      ]).timeout(const Duration(seconds: 1), onTimeout: () {});
      if (_stop.isCompleted) return;
      if (_busy) {
        throw const _Problem(
          'busy',
          'Tailscale already uses port 443 of this computer for something '
              'else.',
        );
      }
      // It gave the link and does not wait: the next try finds the yes.
      if (_asked != null && !_opened && await child.exitCode == 0) return;
      if (_last.isNotEmpty) stderr.writeln('tailscale: $_last');
      throw _Problem(
        'failed',
        _opened
            ? 'Tailscale closed the tunnel.'
            : 'Tailscale could not open the tunnel.',
      );
    } finally {
      // The tunnel first: it must not outlive the door.
      await _endChild();
      await door?.close();
    }
  }

  void _line(String line, String publicUrl) {
    if (_stop.isCompleted || line.trim().isEmpty) return;
    _last = line.trim();
    if (_busyWords.hasMatch(line)) _busy = true;
    if (_opened) return;
    if (line.contains('Available on the internet:')) {
      _opened = true;
      _say({'state': 'open', 'url': '$publicUrl/mcp'});
    } else {
      // Funnel and the certificates can each ask, so there can be two links.
      // A link to help in an error is not a question.
      final link = _askLink.stringMatch(line);
      if (link == null || link == _asked) return;
      _say({'state': 'allow', 'url': _asked = link});
    }
  }

  static final _askLink = RegExp(r'https://login\.tailscale\.com/\S+');

  // Tailscale's words (ipn/ipnlocal/serve.go): "foreground listener already
  // exists for port 443", "port 443 is already serving".
  static final _busyWords = RegExp(
    r'already (exists|serving|in use|being served)',
    caseSensitive: false,
  );

  Future<Process> _start(String program, List<String> arguments) async {
    try {
      return _child = await Process.start(
        program,
        arguments,
        // Without it the program of the Mac app opens its window.
        environment: const {'TAILSCALE_BE_CLI': '1'},
      );
    } on ProcessException {
      throw const _Problem(
        'no-tailscale',
        'Tailscale is not installed on this computer.',
      );
    }
  }

  /// The address of this computer on the internet; '' after a stop.
  Future<String> _publicUrl(String program) async {
    const off = _Problem(
      'tailscale-off',
      'Tailscale is not connected. Open it and sign in.',
    );
    final child = await _start(program, const ['status', '--json']);
    unawaited(child.stderr.drain<void>());
    final text = await Future.any<String?>([
      child.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .then((text) async => await child.exitCode == 0 ? text : ''),
      _stop.future.then((_) => null),
    ]).timeout(const Duration(seconds: 15), onTimeout: () => null);
    if (_stop.isCompleted) return '';
    if (text == null) {
      throw const _Problem('failed', 'Tailscale does not answer.');
    }
    if (text.isEmpty) throw off;
    try {
      final status = jsonDecode(text) as Map;
      if (status['BackendState'] != 'Running') throw off;
      final name = (status['Self'] as Map)['DNSName'] as String;
      return checkPublicUrl('https://${name.replaceFirst(RegExp(r'\.$'), '')}');
    } on FormatException {
      throw _noName;
    } on TypeError {
      throw _noName;
    }
  }

  static const _noName = _Problem(
    'failed',
    'Tailscale gives no name for this computer.',
  );

  /// Ends the running Tailscale program with all it started: `tailscale` can
  /// be a small script around the real one, which would go on without it.
  Future<void> _endChild() async {
    final child = _child;
    if (child == null) return;
    final below = _below(child.pid, await _parents());
    void kill(ProcessSignal signal) {
      child.kill(signal);
      for (final pid in below) {
        Process.killPid(pid, signal);
      }
    }

    kill(ProcessSignal.sigterm);
    final force = Timer(
      const Duration(seconds: 3),
      () => kill(ProcessSignal.sigkill),
    );
    await child.exitCode;
    while (force.isActive && below.any((await _parents()).containsKey)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    force.cancel();
  }

  static List<int> _below(int pid, Map<int, int> parents) => [
    for (final MapEntry(key: child, value: parent) in parents.entries)
      if (parent == pid) ...[child, ..._below(child, parents)],
  ];

  /// The parent of each running program; empty where `ps` is not there.
  static Future<Map<int, int>> _parents() async {
    if (Platform.isWindows) return const {};
    try {
      final list = await Process.run('ps', const ['-A', '-o', 'pid=,ppid=']);
      return {
        for (final line in const LineSplitter().convert('${list.stdout}'))
          if (line.trim().split(RegExp(r'\s+')) case [final pid, final parent])
            int.parse(pid): int.parse(parent),
      };
    } on ProcessException {
      return const {};
    }
  }
}
