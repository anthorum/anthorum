import 'dart:convert';
import 'dart:io';

import 'package:anthorum/calendar_feeds.dart';
import 'package:anthorum/calendar_link.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show NoteRef, TaskRef, VaultIndex;
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// A small stand-in for Nextcloud: files, and public links to them.
class _Server {
  late final HttpServer http;
  final files = <String, String>{};
  final shares = <String, String>{};
  final calls = <String>[];
  int? refuseShare;
  int? refuseUnshare;
  int? refuseDelete;
  String? expiration;

  Future<void> start() async {
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final path = request.uri.path;
      calls.add('${request.method} $path');
      final auth = request.headers.value('authorization');
      final answer = request.response;
      Object? data;
      if (auth != 'Basic ${base64Encode(utf8.encode('ana:secret'))}') {
        answer.statusCode = 401;
      } else if (path.contains('/ocs/v2.php/apps/files_sharing/')) {
        if (request.headers.value('ocs-apirequest') != 'true') {
          answer.statusCode = 412;
        } else if (request.method == 'POST') {
          final form = Uri.splitQueryString(body);
          expect(form['shareType'], '3');
          expect(form['permissions'], '1');
          if (refuseShare case final code?) {
            answer.statusCode = code;
          } else {
            shares['7'] = form['path']!;
            data = {
              'id': 7,
              'url': 'http://127.0.0.1:${http.port}/cloud/s/abc',
              'expiration': expiration,
            };
          }
        } else {
          answer.statusCode =
              refuseUnshare ??
              (shares.remove(path.split('/').last) == null ? 404 : 200);
        }
        answer.write(
          jsonEncode({
            'ocs': {
              'meta': {
                'message': answer.statusCode == 403
                    ? 'Public link sharing is disabled'
                    : 'OK',
              },
              'data': data ?? <Object>[],
            },
          }),
        );
      } else {
        final file = Uri.decodeComponent(path).split('/files/ana').last;
        switch (request.method) {
          case 'MKCOL':
            answer.statusCode = 201;
          case 'PUT':
            if (request.headers.value('if-match') == '*' &&
                !files.containsKey(file)) {
              answer.statusCode = 412;
            } else {
              answer.statusCode = files.containsKey(file) ? 204 : 201;
              files[file] = body;
            }
          case 'DELETE':
            answer.statusCode =
                refuseDelete ?? (files.remove(file) == null ? 404 : 204);
        }
      }
      await answer.close();
    });
  }

  NextcloudConfig get config => NextcloudConfig(
    serverUrl: 'http://127.0.0.1:${http.port}/cloud/',
    username: 'ana',
    password: 'secret',
  );
}

void main() {
  late _Server server;

  setUp(() async {
    server = _Server();
    await server.start();
  });
  tearDown(() => server.http.close(force: true));

  test('makes a read-only link to a file outside the vault folder', () async {
    final link = await CalendarLinkServer(server.config).create('ONE');
    expect(
      server.files.keys.single,
      startsWith('/Anthorum calendar/calendar-'),
    );
    expect(server.files.values.single, 'ONE');
    expect(server.shares['7'], server.files.keys.single);
    expect(link.url, endsWith('/cloud/s/abc/download'));
    expect(link.ends, isNull);
    final back = CalendarLink.fromJson(jsonDecode(jsonEncode(link)))!;
    expect(back.toJson(), link.toJson());
    await CalendarLinkServer(server.config).update(back, 'TWO');
    expect(server.files.values.single, 'TWO');
    await CalendarLinkServer(server.config).remove(back);
    expect(server.files, isEmpty);
    expect(server.shares, isEmpty);
    // Off twice is off.
    await CalendarLinkServer(server.config).remove(back);
  });

  test('a refused link leaves no file and says why', () async {
    server.refuseShare = 403;
    await expectLater(
      CalendarLinkServer(server.config).create('ONE'),
      throwsA(
        isA<HttpException>().having(
          (e) => calendarLinkReason(e),
          'reason',
          'Public link sharing is disabled',
        ),
      ),
    );
    expect(server.files, isEmpty);
  });

  test('keeps the day the server ends the link', () async {
    server.expiration = '2027-01-31 00:00:00';
    final link = await CalendarLinkServer(server.config).create('ONE');
    expect(link.ends, '2027-01-31');
  });

  test('a file deleted on the server is not brought back', () async {
    final link = await CalendarLinkServer(server.config).create('ONE');
    server.files.clear();
    await expectLater(
      CalendarLinkServer(server.config).update(link, 'TWO'),
      throwsStateError,
    );
    expect(server.files, isEmpty);
  });

  test('another account cannot touch the link', () async {
    final link = await CalendarLinkServer(server.config).create('ONE');
    final other = CalendarLinkServer(
      NextcloudConfig(
        serverUrl: server.config.serverUrl,
        username: 'ben',
        password: 'secret',
      ),
    );
    final before = server.calls.length;
    expect(() => other.update(link, 'TWO'), throwsStateError);
    await expectLater(other.remove(link), throwsStateError);
    expect(server.calls.length, before);
  });

  test('only a Nextcloud account can make a link', () {
    final config = server.config;
    expect(CalendarLinkServer.canUse(config), isTrue);
    expect(CalendarLinkServer.canUse(null), isFalse);
    expect(
      CalendarLinkServer.canUse(
        NextcloudConfig(
          serverUrl: config.serverUrl,
          username: 'ana',
          password: 'secret',
          kind: 'webdav',
        ),
      ),
      isFalse,
    );
  });

  group('in the app', () {
    late WorkspaceController controller;
    late LocalVaultStorage storage;

    VaultIndex index(String task) => VaultIndex(
      notesByPath: const {
        'notes/a.typ': NoteRef(
          id: 'a',
          path: 'notes/a.typ',
          title: 'A',
          kind: 'note',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: const {},
      tasks: [
        TaskRef(
          id: 't',
          notePath: 'notes/a.typ',
          text: task,
          due: DateTime.now().toIso8601String().split('T').first,
        ),
      ],
    );

    String page({String tags = '()', String taskTags = '()'}) =>
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "a", title: "A", tags: $tags)\n'
        '#tylog.task(text: "Buy paint", id: "t", tags: $taskTags)\n';

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('anthorum_cal_link_');
      storage = LocalVaultStorage(dir);
      controller = WorkspaceController(taskScheduler: TaskScheduler())
        ..calendarLinkDelay = Duration.zero
        ..vault = Vault.withStorage(storage)
        ..cloud = server.config
        ..index = index('Buy paint');
      await storage.writeText(Vault.settingsPath, '{"keep":1}');
      await storage.writeText('notes/a.typ', page());
      addTearDown(() => deleteTempDir(dir));
      addTearDown(controller.dispose);
    });

    Future<Map<String, Object?>> settings() async =>
        (jsonDecode(await storage.readText(Vault.settingsPath)) as Map).cast();

    test('nothing leaves the device until it is switched on', () async {
      await controller.refreshCalendarFeeds(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.calls, isEmpty);
    });

    test('on, a change, and off', () async {
      await controller.setCalendarLink(true);
      expect(
        parseIcsCalendar(server.files.values.single).single.title,
        'Buy paint',
      );
      final saved = await settings();
      expect(saved['keep'], 1);
      expect(
        (saved['calendarLink'] as Map)['url'],
        controller.calendarLink!.url,
      );

      // The same calendar is not sent again; a changed one is.
      int puts() => server.calls.where((c) => c.startsWith('PUT')).length;
      await controller.refreshCalendarFeeds(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(puts(), 1);
      controller.index = index('Buy brushes');
      await controller.refreshCalendarFeeds(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(puts(), 2);
      expect(server.files.values.single, contains('Buy brushes'));

      await controller.setCalendarLink(false);
      expect(controller.calendarLink, isNull);
      expect(server.files, isEmpty);
      expect(server.shares, isEmpty);
      expect((await settings()).containsKey('calendarLink'), isFalse);
    });

    test('stays on while the server does not end the link', () async {
      await controller.setCalendarLink(true);
      server.refuseUnshare = 500;
      await expectLater(controller.setCalendarLink(false), throwsException);
      expect(controller.calendarLink, isNotNull);
      expect((await settings())['calendarLink'], isNotNull);
    });

    test('a page that just became private stays out before the scan', () async {
      Future<int> events() async =>
          parseIcsCalendar((await controller.ownCalendar())!).length;
      expect(await events(), 1);
      await storage.writeText('notes/a.typ', page(tags: '("Private",)'));
      expect(await events(), 0);
      await storage.writeText('notes/a.typ', page(taskTags: '("private",)'));
      expect(await events(), 0);
      await storage.writeText('notes/a.typ', page());
      expect(await events(), 1);
      // Typed, but not saved yet.
      controller
        ..note = 'notes/a.typ'
        ..source = page(tags: '("private",)')
        ..dirty = true;
      expect(await events(), 0);
      controller.dirty = false;
      await storage.delete('notes/a.typ');
      expect(await events(), 0);
    });

    test('saving a page as private takes it out of the link', () async {
      await controller.setCalendarLink(true);
      expect(server.files.values.single, contains('Buy paint'));
      await controller.mutateNote(
        'notes/a.typ',
        (_) => page(tags: '("private",)'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(server.files.values.single, isNot(contains('Buy paint')));
    });

    test('is off when the link ended but its file stayed', () async {
      await controller.setCalendarLink(true);
      server.refuseDelete = 500;
      expect(await controller.setCalendarLink(false), isFalse);
      expect(controller.calendarLink, isNull);
      expect(server.shares, isEmpty);
      expect((await settings()).containsKey('calendarLink'), isFalse);
    });

    test("another account's link can be forgotten here", () async {
      await controller.setCalendarLink(true);
      controller.cloud = NextcloudConfig(
        serverUrl: server.config.serverUrl,
        username: 'ben',
        password: 'secret',
      );
      final before = server.calls.length;
      await expectLater(controller.setCalendarLink(false), throwsStateError);
      expect(controller.calendarLink, isNotNull);
      await controller.setCalendarLink(false, forget: true);
      expect(controller.calendarLink, isNull);
      expect((await settings()).containsKey('calendarLink'), isFalse);
      // Its password never goes to the other account's server.
      expect(server.calls.length, before);
    });

    test('says when the calendar could not be sent', () async {
      await controller.setCalendarLink(true);
      controller.cloud = null;
      controller.index = index('Buy brushes');
      await controller.refreshCalendarFeeds(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(controller.calendarLinkError, 'Nextcloud is not connected');
    });
  });
}
