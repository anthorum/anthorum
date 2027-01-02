import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/vault.dart' show Vault, emptyDailyTemplate;
import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import 'support/workspace.dart';

/// The person types once while a page is written.
class _TypingVault extends MemoryVault {
  void Function()? typing;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await super.writeBytes(path, bytes);
    if (!path.endsWith('.typ')) return;
    final type = typing;
    typing = null;
    type?.call();
  }
}

class _LockedCalendars extends MemoryVault {
  var locked = false;
  var lockAfterWrite = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await super.writeBytes(path, bytes);
    if (lockAfterWrite && path.endsWith('calendars.json')) locked = true;
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    if (locked && path.endsWith('calendars.json')) {
      throw FileSystemException('In use', path);
    }
    return super.readBytes(path);
  }

  @override
  Future<String> readText(String path) async =>
      utf8.decode(await readBytes(path));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final defaultRetryDelays = NextcloudSync.connectionRetryDelays;
  final defaultBusyRetryDelays = NextcloudSync.busyRetryDelays;
  setUp(() {
    NextcloudSync.connectionRetryDelays = const [Duration.zero];
    NextcloudSync.busyRetryDelays = const [Duration.zero];
  });
  tearDown(() => NextcloudSync.busyRetryDelays = defaultBusyRetryDelays);
  tearDown(() => NextcloudSync.connectionRetryDelays = defaultRetryDelays);

  test(
    'calendar bodies cache offline, refresh after six hours, and materialize once',
    () async {
      final storage = MemoryVault();
      var now = DateTime(2026, 10, 8);
      var calls = 0;
      var offline = false;
      var course = 'Ética';
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
        fetchFeed: (url) async {
          calls++;
          if (offline) throw const SocketException('offline');
          if (url == _labUrl) return 'BEGIN:VCALENDAR\nEND:VCALENDAR';
          return jsonEncode([
            {
              'date': '2026-10-08',
              'start': '19:00',
              'end': '21:00',
              'course': course,
              'groups': ['MCIA003N01'],
              'teachers': ['Ana'],
              'rooms': ['020'],
            },
          ]);
        },
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'events', name: 'Events', path: '/events'),
        storage: storage,
      );
      await storage.writeText(
        Vault.settingsPath,
        jsonEncode({
          'calendars': {
            'classesUrl': _classesUrl,
            'group': 'MCIA003N01',
            'labUrl': _labUrl,
          },
        }),
      );
      await controller.refreshCalendarFeeds();
      expect(calls, 2);
      final event = controller.feedEvents.single;
      expect(
        controller.calendar.any((item) => item.notePath == event.path),
        isTrue,
      );
      expect(controller.calendarDayMarks.refs, contains('2026-10-08'));
      expect(await storage.exists(event.path), isFalse);
      await Future.wait([
        controller.materializeEvent(event.path),
        controller.materializeEvent(event.path),
      ]);
      await storage.writeText(
        event.path,
        '${await storage.readText(event.path)}\nMy class notes',
      );
      await controller.materializeEvent(event.path);
      expect(await storage.readText(event.path), contains('My class notes'));
      await controller.refreshCalendarFeeds();
      expect(calls, 2);
      offline = true;
      now = now.add(const Duration(hours: 6));
      await controller.refreshCalendarFeeds();
      expect(calls, 4);
      expect(controller.feedEvents.single.id, event.id);
      offline = false;
      course = 'Another course';
      await controller.refreshCalendarFeeds(force: true);
      final source = await storage.readText(event.path);
      expect(source, contains('cancelled'));
      expect(source, contains('My class notes'));
      await controller.shutdown();
    },
  );

  test('a changed list of calendars is known before it is saved', () async {
    final storage = MemoryVault();
    final answer = Completer<String>();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) => answer.future,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'list', name: 'List', path: '/list'),
      storage: storage,
    );
    Map<String, dynamic> feed(String id) => {
      'id': id,
      'kind': 'ics',
      'name': id,
      'url': 'https://example.org/$id.ics',
    };
    List<Object?> shown() => [
      for (final feed in controller.calendarSettings['feeds'] as List)
        (feed as Map)['id'],
    ];
    // The first save waits for the server; the second waits for the first.
    final first = controller.configureCalendars({
      'feeds': [feed('one')],
    });
    await pumpEventQueue();
    final second = controller.configureCalendars({
      'feeds': [feed('one'), feed('two')],
    });
    expect(shown(), ['one', 'two']);
    await pumpEventQueue();
    expect(shown(), ['one', 'two']);
    answer.complete('BEGIN:VCALENDAR\nEND:VCALENDAR');
    await Future.wait([first, second]);
    expect(shown(), ['one', 'two']);
    final saved = jsonDecode(
      await storage.readText(WorkspaceController.calendarsSyncPath),
    );
    expect([for (final feed in saved['feeds']) feed['id']], ['one', 'two']);
    await controller.shutdown();
  });

  test('a refresh from before a save keeps the saved list', () async {
    final storage = _LockedCalendars();
    final answer = Completer<String>();
    Map<String, dynamic> feed(String id) => {
      'id': id,
      'kind': 'ics',
      'name': id,
      'url': 'https://example.org/$id.ics',
    };
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) => answer.future,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'late', name: 'Late', path: '/late'),
      storage: storage,
    );
    await storage.writeText(
      WorkspaceController.calendarsSyncPath,
      jsonEncode({
        'feeds': [feed('one')],
      }),
    );
    final before = controller.refreshCalendarFeeds(force: true);
    await pumpEventQueue();
    expect(controller.calendarSettings['feeds'], hasLength(1));
    // The refresh after the save can't read the list.
    storage.lockAfterWrite = true;
    final saved = controller.configureCalendars({
      'feeds': [feed('one'), feed('two')],
    });
    await pumpEventQueue();
    answer.complete('BEGIN:VCALENDAR\nEND:VCALENDAR');
    await Future.wait([before, saved]);
    expect(storage.locked, isTrue);
    expect(controller.calendarSettings['feeds'], hasLength(2));
    storage.locked = false;
    await controller.shutdown();
  });

  test('calendars are saved while a server does not answer', () async {
    final storage = MemoryVault();
    final answer = Completer<String>();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) => answer.future,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'slow', name: 'Slow', path: '/slow'),
      storage: storage,
    );
    Map<String, dynamic> feed(String id) => {
      'id': id,
      'kind': 'ics',
      'name': id,
      'url': 'https://example.org/$id.ics',
    };
    Future<List<Object?>> saved() async => [
      for (final feed in jsonDecode(
        await storage.readText(WorkspaceController.calendarsSyncPath),
      )['feeds'])
        feed['id'],
    ];
    final first = controller.configureCalendars({
      'feeds': [feed('one')],
    });
    await pumpEventQueue();
    expect(await saved(), ['one']);
    final second = controller.configureCalendars({
      'feeds': [feed('one'), feed('two')],
    });
    await pumpEventQueue();
    expect(await saved(), ['one', 'two']);
    answer.complete(
      'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:e\nDTSTART:20261008T190000\n'
      'SUMMARY:E\nEND:VEVENT\nEND:VCALENDAR',
    );
    await Future.wait([first, second]);
    expect(controller.feedEvents.map((e) => e.id), ['one:e', 'two:e']);
    await controller.shutdown();
  });

  test(
    'a mark that could not be saved is written by the next refresh',
    () async {
      final storage = MemoryVault();
      var place = 'Room 1';
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        fetchFeed: (_) async =>
            'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:e\nDTSTART:20261008T190000\n'
            'SUMMARY:E\nLOCATION:$place\nEND:VEVENT\nEND:VCALENDAR',
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'mark', name: 'Mark', path: '/mark'),
        storage: storage,
      );
      await controller.configureCalendars({
        'feeds': [
          {
            'id': 'one',
            'kind': 'ics',
            'name': 'One',
            'url': 'https://example.org/one.ics',
          },
        ],
      });
      final path = controller.feedEvents.single.path;
      await controller.materializeEvent(path);
      // The page stands open: its save says false instead of throwing.
      controller.replaceNote(path, await storage.readText(path));
      storage.failNotes = true;
      place = 'Room 2';
      await controller.refreshCalendarFeeds(force: true);
      final cache = controller.calendarSettings['cache'] as Map;
      expect(
        (cache['one'] as Map)['error'],
        'A page of a changed event could not be saved.',
      );
      storage.failNotes = false;
      await controller.refreshCalendarFeeds(force: true);
      expect(
        await storage.readText(path),
        contains('"source_status": "changed"'),
      );
      await controller.shutdown();
    },
  );

  test('a mark that was saved counts, also when typing goes on', () async {
    final storage = _TypingVault();
    var place = 'Room 1';
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) async =>
          'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:e\nDTSTART:20261008T190000\n'
          'SUMMARY:E\nLOCATION:$place\nEND:VEVENT\nEND:VCALENDAR',
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'mark', name: 'Mark', path: '/mark'),
      storage: storage,
    );
    await controller.configureCalendars({
      'feeds': [
        {
          'id': 'one',
          'kind': 'ics',
          'name': 'One',
          'url': 'https://example.org/one.ics',
        },
      ],
    });
    final path = controller.feedEvents.single.path;
    await controller.materializeEvent(path);
    controller.replaceNote(path, await storage.readText(path));
    storage.typing = () => controller.edit('${controller.source}\nTyped');
    place = 'Room 2';
    await controller.refreshCalendarFeeds(force: true);
    final cache = controller.calendarSettings['cache'] as Map;
    expect((cache['one'] as Map)['error'], isNull);
    expect(controller.source, contains('Typed'));
    expect(
      await storage.readText(path),
      contains('"source_status": "changed"'),
    );
    await controller.shutdown();
  });

  test('migrates legacy calendar keys without changing event ids', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (url) async => url == _labUrl
          ? 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:lab-1\nDTSTART:20261008T190000\nSUMMARY:Lab\nEND:VEVENT\nEND:VCALENDAR'
          : jsonEncode([
              {
                'date': '2026-10-08',
                'start': '19:00',
                'end': '21:00',
                'course': 'Class',
                'groups': ['G1'],
              },
            ]),
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'migration', name: 'Migration', path: '/migration'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'classesUrl': _classesUrl,
          'group': 'G1',
          'labUrl': _labUrl,
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    final ids = {for (final event in controller.feedEvents) event.id};
    expect(controller.calendarSettings['feeds'], hasLength(2));
    expect(controller.calendarSettings['feeds'][0]['id'], 'classes');
    expect(controller.calendarSettings['feeds'][1]['id'], 'lab');
    expect(
      ids,
      contains(
        sha1
            .convert(utf8.encode('2026-10-08|19:00|Class|G1'))
            .toString()
            .substring(0, 16),
      ),
    );
    expect(ids, contains('lab-1'));
  });

  test('two ICS feeds and one IADE feed are fetched and merged', () async {
    final storage = MemoryVault();
    final urls = <String>[];
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (url) async {
        urls.add(url);
        if (url.endsWith('one.ics')) {
          return 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:one\nDTSTART:20261008T190000\nSUMMARY:One\nEND:VEVENT\nEND:VCALENDAR';
        }
        if (url.endsWith('two.ics')) {
          return 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:two\nDTSTART:20261009T190000\nSUMMARY:Two\nEND:VEVENT\nEND:VCALENDAR';
        }
        return jsonEncode([
          {
            'date': '2026-10-10',
            'start': '19:00',
            'end': '20:00',
            'course': 'Class',
            'groups': ['G1'],
          },
        ]);
      },
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'three', name: 'Three', path: '/three'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'feeds': [
            {
              'id': 'one',
              'kind': 'ics',
              'name': 'One',
              'url': 'https://example.org/one.ics',
              'hours': 6,
            },
            {
              'id': 'two',
              'kind': 'ics',
              'name': 'Two',
              'url': 'https://example.org/two.ics',
              'hours': 6,
            },
            {
              'id': 'classes',
              'kind': 'iade-timetable',
              'name': 'Classes',
              'url': _classesUrl,
              'hours': 6,
              'group': 'G1',
            },
          ],
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(urls, [
      'https://example.org/one.ics',
      'https://example.org/two.ics',
      _classesUrl,
    ]);
    expect(
      controller.feedEvents.map((event) => event.title),
      containsAll(['One', 'Two', 'Class']),
    );
  });

  test('deleting a feed drops its cached events', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (url) async =>
          'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:${url.endsWith('one.ics') ? 'one' : 'two'}\nDTSTART:20261008T190000\nSUMMARY:${url.endsWith('one.ics') ? 'One' : 'Two'}\nEND:VEVENT\nEND:VCALENDAR',
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'delete', name: 'Delete', path: '/delete'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'feeds': [
            {
              'id': 'one',
              'kind': 'ics',
              'name': 'One',
              'url': 'https://example.org/one.ics',
              'hours': 6,
            },
            {
              'id': 'two',
              'kind': 'ics',
              'name': 'Two',
              'url': 'https://example.org/two.ics',
              'hours': 6,
            },
          ],
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents, hasLength(2));
    await controller.configureCalendars({
      'feeds': [
        {
          'id': 'one',
          'kind': 'ics',
          'name': 'One',
          'url': 'https://example.org/one.ics',
          'hours': 6,
        },
      ],
    });
    expect(controller.feedEvents.map((event) => event.id), ['one:one']);
  });

  for (final legacy in [false, true]) {
    test(
      legacy
          ? 'calendar feeds keep URLs saved in the feed cache (upgrade)'
          : 'fresh vault fetches no calendar feeds',
      () async {
        final storage = MemoryVault();
        final urls = <String>[];
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: ScanInspector(),
          reconcileTasks: (_) async {},
          fetchFeed: (url) async {
            urls.add(url);
            return url == _labUrl ? 'BEGIN:VCALENDAR\nEND:VCALENDAR' : '[]';
          },
        );
        addTearDown(controller.dispose);
        await controller.openVault(
          const VaultEntry(id: 'feeds', name: 'Feeds', path: '/feeds'),
          storage: storage,
        );
        if (legacy) {
          await storage.writeText(
            Vault.settingsPath,
            jsonEncode({
              'calendars': {
                'cache': {
                  'classes': {'url': _classesUrl, 'body': '[]'},
                  'lab': {'url': _labUrl, 'body': ''},
                },
              },
            }),
          );
        }
        await controller.refreshCalendarFeeds(force: true);
        expect(urls, legacy ? [_classesUrl, _labUrl] : isEmpty);
        await controller.shutdown();
      },
    );
  }

  test('a legacy feed whose URL was cleared stays off', () async {
    final storage = MemoryVault();
    final urls = <String>[];
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      now: () => DateTime(2026, 10, 8),
      fetchFeed: (url) async {
        urls.add(url);
        return '[]';
      },
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'off', name: 'Off', path: '/off'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'classesUrl': '',
          'labUrl': '',
          'group': 'G1',
          'cache': {
            'classes': {
              'url': _classesUrl,
              'fetched': '2026-10-08T00:00:00.000',
              'body': jsonEncode([
                {
                  'date': '2026-10-08',
                  'start': '19:00',
                  'end': '21:00',
                  'course': 'Old class',
                  'groups': ['G1'],
                },
              ]),
            },
          },
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(urls, isEmpty);
    expect(controller.feedEvents, isEmpty);
    await controller.shutdown();
  });

  test('calendars that were not read are not saved over', () async {
    final storage = _LockedCalendars();
    const path = '_system/settings/calendars.json';
    WorkspaceController made() => WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) async => throw const SocketException('offline'),
    );
    const entry = VaultEntry(id: 'v', name: 'V', path: '/v');
    final first = made();
    addTearDown(first.dispose);
    await first.openVault(entry, storage: storage);
    await first.shutdown();
    await storage.writeText(path, '{"feeds":[{"id":"a","kind":"ics"}]}');
    final kept = await storage.readText(path);

    storage.locked = true;
    final controller = made();
    addTearDown(controller.dispose);
    await controller.openVault(entry, storage: storage);
    await controller.refreshCalendarFeeds();
    expect(controller.calendarSettings['unread'], isTrue);
    storage.locked = false;
    await expectLater(
      controller.configureCalendars({'feeds': const [], 'unread': true}),
      throwsA(isA<FileSystemException>()),
    );
    expect(await storage.readText(path), kept);
    expect(controller.calendarSettings['unread'], isNull);
    expect(controller.calendarSettings['feeds'], hasLength(1));

    // Saved, and the list can't be read right after: the new one is known.
    storage.lockAfterWrite = true;
    await controller.configureCalendars({
      'feeds': [
        for (final id in ['a', 'b']) {'id': id, 'kind': 'ics'},
      ],
    });
    expect(storage.locked, isTrue);
    expect(controller.calendarSettings['feeds'], hasLength(2));
    storage.locked = false;
    await controller.shutdown();
  });

  test('a change keeps what a sync brought since the list was shown', () async {
    final storage = MemoryVault();
    const path = '_system/settings/calendars.json';
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) async => throw const SocketException('offline'),
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'v', name: 'V', path: '/v'),
      storage: storage,
    );
    Map<String, Object?> feed(String id, [String name = 'n']) => {
      'id': id,
      'kind': 'ics',
      'name': name,
    };
    final shown = [feed('a'), feed('b'), feed('c'), feed('d')];
    await storage.writeText(path, jsonEncode({'feeds': shown}));
    await controller.refreshCalendarFeeds(force: true);
    // The other device added e, renamed b and removed c.
    await storage.writeText(
      path,
      jsonEncode({
        'feeds': [feed('a'), feed('b', 'theirs'), feed('d'), feed('e')],
      }),
    );
    // Here a got a name, d went and f came.
    await controller.configureCalendars({
      'before': shown,
      'feeds': [feed('a', 'mine'), feed('b'), feed('c'), feed('f')],
    });
    final wanted = [
      feed('a', 'mine'),
      feed('b', 'theirs'),
      feed('e'),
      feed('f'),
    ];
    expect((jsonDecode(await storage.readText(path)) as Map)['feeds'], wanted);
    expect(controller.calendarSettings['feeds'], wanted);
    await controller.shutdown();
  });

  test(
    'a list that was damaged when read is read again before a save',
    () async {
      final storage = MemoryVault();
      const path = '_system/settings/calendars.json';
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        fetchFeed: (_) async => throw const SocketException('offline'),
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'v', name: 'V', path: '/v'),
        storage: storage,
      );
      const whole = '{"feeds":[{"id":"a","kind":"ics"}]}';
      await storage.writeText(path, whole.substring(0, 12)); // Half written.
      await controller.refreshCalendarFeeds(force: true);
      await storage.writeText(path, whole);
      await expectLater(
        controller.configureCalendars({'feeds': const []}),
        throwsA(isA<FileSystemException>()),
      );
      expect(await storage.readText(path), whole);
      expect(controller.calendarSettings['feeds'], hasLength(1));
      // Known now: the next change is saved.
      await controller.configureCalendars({'feeds': const []});
      expect(controller.calendarSettings['feeds'], isEmpty);
      await controller.shutdown();
    },
  );

  test('another address that fails first cancels no events', () async {
    final storage = MemoryVault();
    final now = DateTime(2026, 10, 8);
    String ics(String uid) =>
        'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:$uid\nSUMMARY:Boat $uid\n'
        'DTSTART:20261009T100000Z\nDTEND:20261009T110000Z\nEND:VEVENT\n'
        'END:VCALENDAR';
    var offline = false;
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      now: () => now,
      fetchFeed: (url) async => offline
          ? throw const SocketException('offline')
          : ics(url.contains('one') ? 'one' : 'two'),
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'v', name: 'V', path: '/v'),
      storage: storage,
    );
    Future<void> use(String name) => controller.configureCalendars({
      'feeds': [
        {'id': 'x', 'kind': 'ics', 'url': 'https://example.org/$name.ics'},
      ],
    });
    await use('one');
    final event = controller.feedEvents.single;
    await controller.materializeEvent(event.path);
    expect(await storage.exists(event.path), isTrue);
    offline = true;
    await use('two');
    offline = false;
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents.single.title, contains('two'));
    expect(await storage.readText(event.path), isNot(contains('cancelled')));
    await controller.shutdown();
  });

  test('calendar settings prefer local files', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      now: () => DateTime(2026, 10, 8),
      fetchFeed: (url) async => jsonEncode([
        for (final group in ['G1', 'G2'])
          {
            'date': '2026-10-08',
            'start': '19:00',
            'end': '21:00',
            'course': 'Class $group',
            'groups': [group],
          },
      ]),
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'shared', name: 'Shared', path: '/shared'),
      storage: storage,
    );
    // This device only has an old cache (no group saved): on its own it
    // would migrate an unfiltered feed. The synced list must win.
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'cache': {
            'classes': {'url': _classesUrl, 'body': '[]'},
          },
        },
      }),
    );
    await storage.writeText(
      '_system/settings/calendars.json',
      jsonEncode({
        'feeds': [
          {
            'id': 'classes',
            'kind': 'iade-timetable',
            'name': 'IADE classes',
            'url': _classesUrl,
            'group': 'G1',
          },
        ],
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents.map((e) => e.title), ['Class G1']);

    final original = await storage.readText('_system/settings/calendars.json');
    await storage.writeText(
      '_system/settings/calendars.local.json',
      '{"feeds":[]}',
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents, isEmpty);
    await controller.configureCalendars({'feeds': const []});
    expect(await storage.readText('_system/settings/calendars.json'), original);
    expect(
      jsonDecode(
        await storage.readText('_system/settings/calendars.local.json'),
      )['feeds'],
      isEmpty,
    );
    await storage.delete('_system/settings/calendars.local.json');
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents.map((e) => e.title), ['Class G1']);

    await controller.configureCalendars({'feeds': const []});
    final shared = jsonDecode(
      await storage.readText('_system/settings/calendars.json'),
    );
    expect(shared['feeds'], isEmpty);
    expect(controller.feedEvents, isEmpty);
    await controller.shutdown();
  });

  // `calendar` walks every note twice and sorts; `calendarDayMarks` walks the
  // result again. Both used to run inside the shell's `build()` — guarded only
  // by "a daily note is open", i.e. how the app launches — so they re-ran on
  // every autosave, sync tick and tab tap.
  test('calendar is derived once per index, not per build', () async {
    final storage = MemoryVault();
    // Lazy daily creation requires an explicit persisted note fixture.
    await Vault.withStorage(storage).ensureCreated();
    const daily = 'daily/2026/10/2026-10-05.typ';
    await storage.writeText(daily, '${emptyDailyTemplate(daily)}Fixture body');
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);

    await controller.openVault(
      const VaultEntry(id: 'cal', name: 'Cal', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);

    final calendar = controller.calendar;
    final marks = controller.calendarDayMarks;
    // Non-empty first: `calendar` is non-nullable and defaults to `const []`,
    // so `isNotNull` was dead and identity between two `const []`s is trivially
    // true — the assertions below only mean something once there is something
    // to reuse.
    expect(calendar, isNotEmpty);
    expect(marks.daily, isNotEmpty);
    expect(
      identical(controller.calendar, calendar),
      isTrue,
      reason:
          'reading it again must not recompute — that was the per-frame bug',
    );
    expect(identical(controller.calendarDayMarks, marks), isTrue);
    // This identity is the whole contract. VaultIndex.calendar walks every
    // note twice, allocates per daily, per date ref and per due task, and
    // sorts the result — 20-40 ms on a 6,200-note vault — and it used to run
    // inside the shell build(), so every autosave, sync tick and tab tap paid
    // it. Caching it here is what fixed that, and reusing the same instance is
    // how you can tell it is still cached.

    // A rebuild republishes it, even though the index object is retained.
    final revision = controller.indexRevision;
    await controller.rebuildIndex();
    await waitUntil(() => controller.indexRevision > revision);
    expect(
      identical(controller.calendar, calendar),
      isFalse,
      reason: 'a new index revision must republish the derived calendar',
    );

    // Closing a vault must not leave the previous vault's calendar behind.
    controller.close('closed');
    expect(controller.calendar, isEmpty);
    expect(controller.communities, isNull);
  });
}

const _classesUrl = 'https://example.org/classes.json';

const _labUrl = 'https://example.org/lab.ics';
