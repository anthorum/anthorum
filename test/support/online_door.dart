import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/online_access.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter_test/flutter_test.dart';

/// Two made-up boxes; 'notes' is the open one.
VaultRegistry onlineRegistry(File file) => VaultRegistry(file, [
  const VaultEntry(id: 'notes', name: 'Notes', path: '/boxes/notes'),
  const VaultEntry(id: 'recipes', name: 'Recipes', path: '/boxes/recipes'),
], 'notes');

/// Stands in for the command line: no test starts a process or goes online.
class FakeDoor {
  final runs = <List<String>>[];
  final timers = <FakeTimer>[];
  late FakeProcess last;
  String? command;
  bool missing = false;
  int keyExit = 0;
  int _keys = 0;

  OnlineAccess access() => OnlineAccess(
    command: '/made-up/anthorum',
    start: _start,
    timer: (wait, then) {
      final timer = FakeTimer(wait, then);
      timers.add(timer);
      return timer;
    },
  );

  Future<Process> _start(String command, List<String> arguments) async {
    this.command = command;
    if (missing) throw ProcessException(command, arguments);
    runs.add(arguments);
    if (arguments.last != '--new-key') return last = FakeProcess();
    return FakeProcess()
      ..say('made-up-key-${++_keys}')
      ..end(keyExit);
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.wait, this.then);
  final Duration wait;
  final void Function() then;

  @override
  bool isActive = true;

  @override
  int get tick => isActive ? 0 : 1;

  @override
  void cancel() => isActive = false;

  void fire() {
    isActive = false;
    then();
  }
}

class FakeProcess extends Fake implements Process {
  final _out = StreamController<List<int>>();
  final _exit = Completer<int>();

  /// Does not end when its stdin closes.
  bool deaf = false;
  bool closed = false;
  bool killed = false;

  void say(Object line) {
    if (_out.isClosed) return;
    _out.add(utf8.encode('${line is String ? line : jsonEncode(line)}\n'));
  }

  void end(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
    unawaited(_out.close());
  }

  @override
  Stream<List<int>> get stdout => _out.stream;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode => _exit.future;

  @override
  late final IOSink stdin = _Stdin(this);

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    end(-9);
    return true;
  }
}

class _Stdin extends Fake implements IOSink {
  _Stdin(this.process);
  final FakeProcess process;

  @override
  Future<void> close() async {
    process.closed = true;
    if (!process.deaf) process.end(0);
  }
}
