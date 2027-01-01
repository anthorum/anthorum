import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/desktop_updater.dart' show quitForUpdate;
import 'package:anthorum/diagnostics/error_reports.dart';
import 'package:anthorum/diagnostics/report_queue.dart';
import 'package:anthorum/diagnostics/report_text.dart';
import 'package:anthorum/vault_service.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// Takes reports like the real server does.
class _Server {
  late final HttpServer _http;
  final bodies = <String>[];
  final paths = <String>[];
  int status = 201;

  /// Part of a file's name that is always answered with 500.
  String? never;

  Future<void> open() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen((request) async {
      final body = await utf8.decodeStream(request);
      final status = never != null && request.uri.path.contains(never!)
          ? 500
          : this.status;
      if (status < 300) {
        bodies.add(body);
        paths.add('${request.method} ${request.uri.path}');
      }
      request.response.statusCode = status;
      await request.response.close();
    });
  }

  String get link => 'http://127.0.0.1:${_http.port}/index.php/s/abc123';
  Future<void> close() => _http.close(force: true);

  List<Map<String, Object?>> get events => [
    for (final body in bodies)
      (jsonDecode(body) as Map).cast<String, Object?>(),
  ];

  Iterable<Object?> get kinds => events.map((e) => e['kind']);
}

// Made up; each stands for something that may never leave the device.
const _private = [
  'Dear diary',
  'Ana Example',
  'hidden-page',
  'top-secret-token',
  'example.org',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support, machines;
  late _Server server;

  setUp(() async {
    // The test binding answers every request with 400 otherwise.
    HttpOverrides.global = null;
    support = await Directory.systemTemp.createTemp('reports');
    machines = await Directory.systemTemp.createTemp('machines');
    server = _Server();
    await server.open();
  });
  tearDown(() async {
    AppLog.listener = null;
    await server.close();
    await deleteTempDir(support);
    await deleteTempDir(machines);
  });

  Future<ErrorReports> open({bool? answer, String? computer}) async {
    final reports = ErrorReports(
      link: server.link,
      deviceId: computer == null
          ? null
          : () => '${machines.path}/$computer/cli-device-id',
    );
    addTearDown(reports.dispose);
    await reports.start(Future.value(support), Future.value('1.2.3+4'));
    if (answer != null) await reports.answer(answer);
    return reports;
  }

  Future<String> onDisk() async => [
    await for (final file in support.list(recursive: true))
      if (file is File) await file.readAsString(),
  ].join('\n');

  test('a build without an address never asks and never sends', () async {
    final reports = ErrorReports(link: '');
    await reports.start(Future.value(support), Future.value('1'));
    await reports.answer(true);
    reports.error('save', StateError('x'), StackTrace.current);
    expect(
      (reports.available, reports.shouldAsk, reports.on),
      (false, false, false),
    );
    expect(support.listSync(), isEmpty);
  });

  test('nothing is kept or sent before the answer, nor after no', () async {
    final reports = await open();
    expect(reports.shouldAsk, isTrue);
    AppLog.tell('save', StateError('x'), StackTrace.current);
    await reports.sendNow();
    expect(support.listSync(), isEmpty);
    await reports.answer(false);
    AppLog.tell('save', StateError('x'), StackTrace.current);
    await reports.sendNow();
    expect(server.bodies, isEmpty);
    expect((await open()).shouldAsk, isFalse, reason: 'it asks once');
  });

  test('after yes a report arrives and says who, what and where', () async {
    final reports = await open(answer: true);
    expect(reports.code, matches(r'^[2-9A-Z]{3}-[2-9A-Z]{3}$'));
    reports.vaultNumbers = () => {'pages': 300};
    try {
      jsonDecode('{');
    } catch (error, stack) {
      AppLog.tell('read the settings', error, stack);
    }
    await reports.sendNow();
    expect(server.kinds, unorderedEquals(['daily', 'read']));
    final event = server.events.firstWhere((e) => e['kind'] == 'read');
    expect(event['version'], '1.2.3+4');
    expect(event['tester'], reports.code);
    expect((event['numbers'] as Map)['vault_pages'], 300);
    expect(event['type'], 'FormatException');
    expect('${event['stack']}', contains('dart:convert'));
    expect(
      server.paths.last,
      matches(
        '^PUT /public.php/dav/files/abc123/'
        r'\d{4}-\d\d-\d\dT\d{6}-[2-9A-Z-]{7}-[0-9a-f]{8}\.json$',
      ),
    );
    expect(reports.lastSent, isNotNull);
    expect((await open()).code, reports.code, reason: 'one code per device');
  });

  test('no words of an error, a page, a file or an address go out', () async {
    final reports = await open(answer: true);
    final secret = _private.join(' ');
    final errors = <Object>[
      StateError(secret),
      FormatException(secret, secret, 3),
      ArgumentError.value(secret, secret, secret),
      Exception(secret),
      secret,
      FileSystemException(secret, '/home/$secret.typ', OSError(secret, 28)),
      PathNotFoundException('/home/$secret.typ', OSError(secret, 2)),
      HttpException(secret, uri: Uri.parse('https://example.org/hidden-page')),
      HandshakeException(secret, OSError(secret, 1)),
      SocketException(secret, address: InternetAddress('127.0.0.1')),
      RangeError(secret),
      AssertionError(secret),
      TestFailure(secret),
      FlutterErrorLike(secret),
    ];
    for (final error in errors) {
      // Callers put the page or the vault behind the verb.
      AppLog.tell(
        'read $secret',
        error,
        StackTrace.fromString('''
#0      Page.save (package:anthorum/vault.dart:12:3)
#1      main (file:///home/Ana Example/hidden-page.dart:1:1)
Dear diary (package:anthorum/top-secret-token.dart:1:1)
'''),
      );
    }
    await reports.sendNow();
    expect(server.bodies.length, greaterThan(errors.length - 2));
    final all = '${server.bodies.join('\n')}\n${await onDisk()}';
    for (final word in _private) {
      expect(all, isNot(contains(word)), reason: word);
    }
    expect(all, contains('Page.save'));
    expect(all, contains('system error 28'));
  });

  test('sentences of Dart that name only code are kept', () {
    String said(void Function() run) {
      try {
        run();
      } catch (error) {
        return describeError(error).value;
      }
      return '';
    }

    dynamic nothing;
    const Object text = 'Dear diary';
    expect(said(() => nothing.save()), contains('save'));
    expect(said(() => text as int), contains("type 'String'"));
    expect(said(() => (nothing as String?)!), contains('Null check'));
    expect(said(() => [1][4]), 'index out of range');
  });

  test('the same trouble goes out three times a day', () async {
    final reports = await open(answer: true);
    for (var i = 0; i < 20; i++) {
      reports.error('save', StateError('$i'), StackTrace.empty);
    }
    await reports.sendNow();
    expect(server.kinds.where((k) => k == 'save').length, 3);
  });

  test('no network: it waits and goes out later; off deletes it', () async {
    final reports = await open(answer: true);
    server.status = 503;
    reports.error('save', StateError('x'), StackTrace.empty);
    await reports.sendNow();
    expect(server.bodies, isEmpty);
    expect(await onDisk(), contains('StateError'));
    server.status = 201;
    // The next start asks the server again.
    final next = await open();
    await next.sendNow();
    expect(server.kinds, contains('save'));
    server.status = 503;
    next.error('open', StateError('x'), StackTrace.empty);
    await next.sendNow();
    await next.answer(false);
    expect(await onDisk(), isNot(contains('StateError')));
  });

  test('a report the server never takes does not hold the others', () async {
    final first = await open(answer: true);
    server.status = 503;
    first.error('save', StateError('x'), StackTrace.empty);
    await first.sendNow();
    final waiting = [
      await for (final file in support.list(recursive: true))
        if (file.path.endsWith('.json') && file.parent.path.endsWith('waiting'))
          file.uri.pathSegments.last,
    ]..sort();
    expect(waiting, hasLength(2));
    server
      ..status = 201
      ..never = waiting.first;
    final next = await open();
    await next.sendNow();
    expect(server.paths, contains(endsWith(waiting.last)));
    expect(await onDisk(), contains('"kind"'), reason: 'it waits');
  });

  test('the counts of a day stay when the app quits', () async {
    final first = await open(answer: true);
    await first.sendNow();
    first.error('sync', const SocketException('x'), StackTrace.empty);
    await first.closed();
    expect(await onDisk(), contains('"n_offline":1'));
  });

  test('an app that ended without closing tells at the next start', () async {
    final first = await open(answer: true);
    await first.sendNow();
    final second = await open();
    await second.sendNow();
    expect(server.kinds, contains('ended'));
    server.bodies.clear();
    await second.closed();
    final third = await open();
    await third.sendNow();
    expect(server.kinds, isNot(contains('ended')));
  });

  test('the answer of one computer does not count on another', () async {
    server.status = 503;
    final first = await open(answer: true, computer: 'one');
    first.error('save', StateError('x'), StackTrace.empty);
    await first.sendNow();
    server.status = 201;
    // The Anthorum folder is copied or synced; the machine folder is not.
    final second = await open(computer: 'two');
    expect((second.shouldAsk, second.on, second.code), (true, false, ''));
    await second.sendNow();
    expect(server.bodies, isEmpty);
    expect(await onDisk(), isNot(contains('StateError')));
    await second.answer(true);
    await second.sendNow();
    expect(server.kinds, ['daily'], reason: 'the other one did not crash');
    expect(server.events.single['tester'], second.code);
    // The first one still has its own answer.
    final again = await open(computer: 'one');
    expect((again.on, again.code), (true, first.code));
  });

  test(
    'an answer from before each computer had a folder is asked again',
    () async {
      // The first report waits on the disk before the next start reads it.
      server.status = 503;
      await (await open(answer: true)).sendNow();
      expect(await onDisk(), contains('"kind": "daily"'));
      final next = await open(computer: 'one');
      expect(next.shouldAsk, isTrue);
      expect(await onDisk(), isEmpty);
    },
  );

  test('a power cut is no crash; a signal closes the mark', () async {
    final first = await open(answer: true);
    await first.sendNow();
    server.bodies.clear();
    final second = await open();
    await second.sendNow();
    final ended = server.events.singleWhere((e) => e['kind'] == 'ended');
    expect(ended['level'], 'warning');
    server.bodies.clear();
    // The process gets a real signal; each app in here would end it.
    final done = Completer<ProcessSignal>();
    first.endBy = (_) {};
    second.endBy = done.complete;
    Process.killPid(pid, ProcessSignal.sigterm);
    expect(await done.future, ProcessSignal.sigterm);
    final third = await open();
    await third.sendNow();
    expect(server.kinds, isNot(contains('ended')));
    await third.answer(false);
  }, skip: Platform.isWindows ? 'Windows has no such signal' : false);

  test('an update that quits the app is no crash', () async {
    final before = ErrorReports.instance;
    addTearDown(() => ErrorReports.instance = before);
    ErrorReports.instance = await open(answer: true);
    await ErrorReports.instance.sendNow();
    await expectLater(
      IOOverrides.runZoned(quitForUpdate, exit: (code) => throw _Quit(code)),
      throwsA(isA<_Quit>()),
    );
    server.bodies.clear();
    final next = await open();
    await next.sendNow();
    expect(server.kinds, isNot(contains('ended')));
  });

  test('a freeze and a slow start are reported', () async {
    final reports = await open(answer: true);
    reports.froze(const Duration(seconds: 6));
    reports.started('open-start', 500);
    reports.started('today-readable', 9000);
    reports.started('sync-done', 9500, {'ok': true});
    await reports.sendNow();
    expect(server.kinds, unorderedEquals(['daily', 'freeze', 'slow']));
  });

  test('a first start that waited for the person is not slow', () async {
    final reports = await open(answer: true);
    reports.started('open-start', 80000);
    reports.started('today-readable', 80500);
    await reports.sendNow();
    expect(server.kinds, ['daily']);
  });

  test('a failed background sync is reported at the next start', () async {
    Future<void> fail() => recordBackgroundFailure(
      support,
      StateError(_private.join(' ')),
      StackTrace.current,
    );

    // Not agreed yet: only the log on the device has it.
    await fail();
    final first = await open(answer: true);
    await first.sendNow();
    expect(server.kinds, isNot(contains(doing('background sync'))));
    expect(await onDisk(), contains('background sync'));

    await fail();
    final next = await open();
    await next.sendNow();
    expect(server.kinds, contains(doing('background sync')));
    for (final word in _private) {
      expect(server.bodies.join(), isNot(contains(word)), reason: word);
    }
  });

  test('the link of a Nextcloud folder is understood', () {
    for (final link in const [
      'https://example.org/s/abc',
      'https://example.org/index.php/s/abc',
    ]) {
      expect(
        ReportFolder.parse(link)!.file('1.json'),
        Uri.parse('https://example.org/public.php/dav/files/abc/1.json'),
      );
    }
    expect(
      ReportFolder.parse(
        'https://example.org/cloud/s/abc',
      )!.file('1.json').path,
      '/cloud/public.php/dav/files/abc/1.json',
    );
    for (final wrong in const [
      '',
      'x',
      'https://example.org/abc',
      'http://example.org/s/abc',
    ]) {
      expect(ReportFolder.parse(wrong), isNull);
    }
  });

  test('no caller of the app log puts a value first', () {
    // "read $path" is cut to "read"; "$path" alone would go out.
    final value = RegExp(
      r'''(\.record|recordEarly|AppLog\.tell|failedLine)\(\s*['"]\$''',
    );
    final found = [
      for (final root in const ['lib', 'packages'])
        for (final file in Directory(root).listSync(recursive: true))
          if (file is File &&
              file.path.endsWith('.dart') &&
              !file.path.contains('/test/') &&
              value.hasMatch(file.readAsStringSync()))
            file.path,
    ];
    // Its first value is the constant kSaveFailed.
    expect(found, ['lib/workspace_note_io.dart']);
  });
}

class _Quit implements Exception {
  _Quit(this.code);
  final int code;
}

class FlutterErrorLike implements Exception {
  FlutterErrorLike(this.words);
  final String words;
  @override
  String toString() => words;
}
