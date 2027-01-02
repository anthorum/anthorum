// ID.1: the online door with its tunnel. Tailscale is a made-up script, always
// named by ANTHORUM_TAILSCALE: no test may start the real one. The vault is
// made up too.
@TestOn('!windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../bin/mcp_funnel.dart';
import '../bin/mcp_http.dart';
import 'support/cli.dart';

void main() {
  const open = 'echo "Available on the internet:"; echo; exec sleep 600';
  const opened = {'state': 'open', 'url': 'https://box.example.ts.net/mcp'};
  const starting = {'state': 'starting'};

  late Directory temp, vault;
  late File tailscale;
  late Process door;
  late StreamIterator<String> lines;
  late Future<String> errors;
  late String key;

  /// A `tailscale` whose `funnel` runs [funnel].
  void fake(
    String funnel, {
    String status =
        '{"BackendState":"Running","Self":{"DNSName":"box.example.ts.net."}}',
  }) {
    File('${temp.path}/status.json').writeAsStringSync(status);
    tailscale.writeAsStringSync('''
#!/bin/sh
cd '${temp.path}'
echo "\$TAILSCALE_BE_CLI \$*" >> calls
if [ "\$1" = status ]; then cat status.json; exit; fi
echo \$\$ > pid
$funnel
''');
    expect(Process.runSync('chmod', ['+x', tailscale.path]).exitCode, 0);
  }

  Future<void> start({String? program, List<String> more = const []}) async {
    door = await Process.start(
      Platform.resolvedExecutable,
      [cliFile, 'mcp', vault.path, '--http', '--funnel', ...more],
      environment: {
        'ANTHORUM_TAILSCALE': program ?? tailscale.path,
        'ANTHORUM_APP_DIR': '${temp.path}/machine',
      },
    );
    addTearDown(() => door.kill(ProcessSignal.sigkill));
    lines = StreamIterator(
      door.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    errors = door.stderr.transform(utf8.decoder).join();
  }

  Future<Object?> next() async =>
      await lines.moveNext() ? jsonDecode(lines.current) : null;

  List<String> calls() => File('${temp.path}/calls').readAsLinesSync();

  int port() => int.parse(calls().last.split(':').last);

  int pid() => int.parse(File('${temp.path}/pid').readAsStringSync().trim());

  bool runs(int pid) => Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

  Future<bool> answers(int port) async {
    try {
      (await Socket.connect('127.0.0.1', port)).destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  Future<void> expectClosed(int code, int pid, int port) async {
    expect(await door.exitCode.timeout(const Duration(seconds: 8)), code);
    expect(runs(pid), isFalse, reason: 'the tunnel still runs');
    expect(await answers(port), isFalse, reason: 'the door is still open');
  }

  Future<void> expectError(String code) async {
    expect(await next(), starting);
    final error = await next() as Map;
    expect(error.keys, ['state', 'code', 'message']);
    expect(error['state'], 'error');
    expect(error['code'], code);
    expect(error['message'], isNot(contains(key)));
    expect(await next(), isNull);
    // Its stdin is still open here: the error alone ends it.
    expect(await door.exitCode.timeout(const Duration(seconds: 8)), 1);
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('anthorum_funnel_');
    addTearDown(() => temp.delete(recursive: true));
    tailscale = File('${temp.path}/tailscale');
    vault = Directory('${temp.path}/box');
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    key = await DoorKeys(
      Directory('${temp.path}/machine/mcp-door'),
      vault,
    ).newKey();
  });

  test('the door answers before the tunnel starts, then it is open', () async {
    fake('curl -s "\$4/.well-known/oauth-protected-resource" > door\n$open');
    await start();
    expect(await next(), starting);
    expect(await next(), opened);
    expect(calls(), [
      '1 status --json',
      '1 funnel --yes --https=443 http://127.0.0.1:${port()}',
    ]);
    expect(
      jsonDecode(File('${temp.path}/door').readAsStringSync()),
      containsPair('resource', opened['url']),
    );
    expect(await answers(port()), isTrue);
    await door.stdin.close();
    await expectClosed(0, pid(), port());
    expect(await next(), isNull);
    expect(await errors, isEmpty);
  });

  test('Funnel is not allowed yet: the link, then it goes on', () async {
    fake('''
echo "Funnel is not enabled on your tailnet." >&2
echo "To enable, visit:" >&2
echo "         https://login.tailscale.com/f/funnel?node=made-up" >&2
while [ ! -e allowed ]; do sleep 0.05; done
echo "Success."
$open''');
    await start();
    expect(await next(), starting);
    expect(await next(), {
      'state': 'allow',
      'url': 'https://login.tailscale.com/f/funnel?node=made-up',
    });
    File('${temp.path}/allowed').createSync();
    expect(await next(), opened);
    await door.stdin.close();
    await expectClosed(0, pid(), port());
  });

  test('Funnel and the certificates ask one after the other', () async {
    fake('''
echo "https://login.tailscale.com/f/funnel?node=made-up"
echo "https://login.tailscale.com/f/serve?node=made-up"
$open''');
    await start();
    expect(await next(), starting);
    for (final what in ['funnel', 'serve']) {
      expect(await next(), {
        'state': 'allow',
        'url': 'https://login.tailscale.com/f/$what?node=made-up',
      });
    }
    expect(await next(), opened);
    await door.stdin.close();
    await expectClosed(0, pid(), port());
  });

  test('a link that Tailscale does not wait for is not an error', () async {
    fake('echo "https://login.tailscale.com/f/funnel?node=made-up"; exit 0');
    await start();
    expect(await next(), starting);
    expect(await next(), containsPair('state', 'allow'));
    await expectClosed(0, pid(), port());
  });

  test('a link to help in an error is no question', () async {
    fake('''
echo "Funnel not available; HTTPS must be enabled. See https://tailscale.com/s/https." >&2
exit 1''');
    await start();
    await expectError('failed');
  });

  for (final signal in [
    ProcessSignal.sigterm,
    ProcessSignal.sigint,
    ProcessSignal.sighup,
  ]) {
    test('$signal closes the tunnel and the door', () async {
      fake(open);
      await start();
      expect(await next(), starting);
      expect(await next(), opened);
      door.kill(signal);
      await expectClosed(0, pid(), port());
    });
  }

  test('a tunnel that does not listen is killed', () async {
    fake('trap "" TERM\n$open');
    await start();
    expect(await next(), starting);
    expect(await next(), opened);
    await door.stdin.close();
    await expectClosed(0, pid(), port());
  });

  test('a script around the real program: that one ends too', () async {
    fake(open);
    final script = File('${temp.path}/wrapper')
      ..writeAsStringSync('#!/bin/sh\n"${tailscale.path}" "\$@"\nexit \$?\n');
    expect(Process.runSync('chmod', ['+x', script.path]).exitCode, 0);
    await start(program: script.path);
    expect(await next(), starting);
    expect(await next(), opened);
    await door.stdin.close();
    await expectClosed(0, pid(), port());
  });

  test('the reader of stdout is gone: a stop, no open tunnel', () async {
    fake('while [ ! -e allowed ]; do sleep 0.05; done\n$open');
    await start();
    expect(await next(), starting);
    await lines.cancel();
    while (!File('${temp.path}/pid').existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    File('${temp.path}/allowed').createSync();
    await expectClosed(0, pid(), port());
  });

  test('the tunnel dies: the door closes', () async {
    fake(open);
    await start();
    expect(await next(), starting);
    expect(await next(), opened);
    Process.killPid(pid(), ProcessSignal.sigkill);
    expect(await next(), containsPair('code', 'failed'));
    await expectClosed(1, pid(), port());
  });

  group('error', () {
    test('no-tailscale', () async {
      await start(program: '${temp.path}/not-there');
      await expectError('no-tailscale');
    });

    test('tailscale-off: signed out, or its service does not run', () async {
      fake(open, status: '{"BackendState":"Stopped","Self":null}');
      await start();
      await expectError('tailscale-off');
      tailscale.writeAsStringSync('#!/bin/sh\nexit 1\n');
      await start();
      await expectError('tailscale-off');
      expect(File('${temp.path}/pid').existsSync(), isFalse);
    });

    test('no-key', () async {
      fake(open);
      Directory('${temp.path}/machine').deleteSync(recursive: true);
      await start();
      await expectError('no-key');
      expect(File('${temp.path}/calls').existsSync(), isFalse);
    });

    test('busy', () async {
      fake(
        'echo "error: foreground already exists under this port" >&2\nexit 1',
      );
      await start();
      await expectError('busy');
      expect(await answers(port()), isFalse);
    });

    test('failed: the tunnel, the name, the port, the box', () async {
      fake('echo "something else" >&2\nexit 1');
      await start();
      await expectError('failed');
      expect(await errors, contains('something else'));

      fake(open, status: '{"BackendState":"Running","Self":{"DNSName":""}}');
      await start();
      await expectError('failed');

      fake(open);
      final other = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(other.close);
      await start(more: ['--port', '${other.port}']);
      await expectError('failed');

      Directory('${vault.path}/.anthorum').deleteSync(recursive: true);
      await start();
      await expectError('failed');
    });
  });

  test('--funnel and --public-url together are a usage error', () async {
    fake(open);
    await start(more: ['--public-url', 'https://door.example.org']);
    expect(await next(), isNull);
    expect(await door.exitCode, 64);
    expect(File('${temp.path}/calls').existsSync(), isFalse);
  });

  test('where Tailscale is looked for', () {
    const places = [
      '/usr/local/bin/tailscale',
      '/opt/homebrew/bin/tailscale',
      '/Applications/Tailscale.app/Contents/MacOS/Tailscale',
    ];
    for (var i = 0; i < places.length; i++) {
      expect(tailscaleProgram({}, exists: places.skip(i).contains), places[i]);
    }
    expect(tailscaleProgram({}, exists: (_) => false), 'tailscale');
    expect(
      tailscaleProgram({'ANTHORUM_TAILSCALE': '/x'}, exists: (_) => true),
      '/x',
    );
  });
}
