import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:anthorum_core/table.dart' show DatabaseViews;
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('news-desk-test');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  test('publish queues unless the vault says now', () async {
    expect(await newsPublishMode(storage), 'queue');
    expect(newsOutboxAction('publish', 'queue'), 'queue');
    await setNewsPublishMode(storage, 'now');
    expect(await newsPublishMode(storage), 'now');
    expect(newsOutboxAction('publish', 'now'), 'publish');
    expect(newsOutboxAction('skip', 'queue'), 'skip');
  });

  test('a decision is one new file in the owner outbox', () async {
    final first = await writeNewsDecision(
      storage,
      owner: 'amadora-news',
      record: 'amadora-1659',
      kind: newsItemKind,
      action: 'skip',
      now: DateTime.utc(2026, 12, 14, 22, 40, 1),
      random: Random(1),
    );
    await writeNewsDecision(
      storage,
      owner: 'amadora-news',
      record: 'channel-nit',
      kind: channelKind,
      action: 'set',
      fields: {
        'status': 'watching',
        'monitor': 'true',
        'tags': ['cultura'],
      },
      now: DateTime.utc(2026, 12, 14, 22, 41),
      random: Random(2),
    );
    final files = (await storage.list(
      path: '_system/outbox/amadora-news',
    )).map((e) => e.path).toList();
    expect(files, hasLength(2));
    expect(
      files,
      contains('_system/outbox/amadora-news/20261214T224001-${first.id}.json'),
    );
    final json = jsonDecode(
      await storage.readText(
        '_system/outbox/amadora-news/20261214T224001-${first.id}.json',
      ),
    );
    expect(json, {
      'schema': 1,
      'id': first.id,
      'record': 'amadora-1659',
      'kind': 'news-item',
      'action': 'skip',
      'at': '2026-12-14T22:40:01.000Z',
      'from': 'tylog',
    });
    final read = await readNewsDecisions(storage, 'amadora-news');
    expect(read.map((d) => d.record), ['amadora-1659', 'channel-nit']);
    expect(read.last.fields['tags'], ['cultura']);
  });

  test('bad decisions write nothing', () async {
    Future<void> write(String kind, String action, [Map<String, Object>? f]) =>
        writeNewsDecision(
          storage,
          owner: 'amadora-news',
          record: 'r1',
          kind: kind,
          action: action,
          fields: f ?? const {},
        );
    await expectLater(write(newsItemKind, 'delete'), throwsFormatException);
    await expectLater(write(channelKind, 'set'), throwsFormatException);
    await expectLater(
      write(channelKind, 'set', {'subscribers': '5'}),
      throwsFormatException,
    );
    await expectLater(
      writeNewsDecision(
        storage,
        owner: '../x',
        record: 'r1',
        kind: newsItemKind,
        action: 'skip',
      ),
      throwsFormatException,
    );
    await expectLater(
      writeNewsDecision(
        storage,
        owner: 'amadora-news',
        record: 'r1',
        kind: newsItemKind,
        action: 'skip',
        reason: 'typo',
      ),
      throwsFormatException,
    );
    expect(await storage.exists('_system/outbox'), isFalse);
    final error = await writeNewsDecision(
      storage,
      owner: 'amadora-news',
      record: 'r1',
      kind: newsItemKind,
      action: 'error',
      reason: 'location',
    );
    expect(error.toJson()['reason'], 'location');
    expect(
      (await readNewsDecisions(storage, 'amadora-news')).single.reason,
      'location',
    );
  });

  test('a decision waits until the bot applied it', () {
    NewsDecision d(String id, String record, String kind, int minute) =>
        NewsDecision(
          id: id,
          record: record,
          kind: kind,
          action: kind == channelKind ? 'set' : 'skip',
          at: DateTime.utc(2026, 12, 14, 22, minute),
        );
    final waiting = waitingNewsDecisions(
      [
        d('a', 'n1', newsItemKind, 1),
        d('b', 'n2', newsItemKind, 2),
        d('c', 'c1', channelKind, 3),
        d('e', 'c2', channelKind, 4),
        d('f', 'gone', newsItemKind, 5),
      ],
      {
        'n1': {'status': 'pending'},
        'n2': {'status': 'skipped'},
        'c1': {'status': 'found', 'decision_id': 'old'},
        'c2': {'status': 'watching', 'decision_id': 'e'},
      },
    );
    expect(waiting.keys, unorderedEquals(['n1', 'c1']));
  });

  test('channel edits show until the bot applied the last one', () {
    NewsDecision set(String id, int minute, Map<String, Object> fields) =>
        NewsDecision(
          id: id,
          record: 'c1',
          kind: channelKind,
          action: 'set',
          at: DateTime.utc(2026, 12, 14, 22, minute),
          fields: fields,
        );
    final decisions = [
      set('a', 1, {'status': 'watching'}),
      set('b', 2, {'monitor': 'true'}),
      set('c', 3, {'status': 'trial'}),
    ];
    expect(pendingChannelFields(decisions, 'c1', {}), {
      'status': 'trial',
      'monitor': 'true',
    });
    expect(pendingChannelFields(decisions, 'c1', {'decision_id': 'b'}), {
      'status': 'trial',
    });
    expect(pendingChannelFields(decisions, 'c1', {'decision_id': 'c'}), {});
  });

  test('saved views are valid and round-trip', () {
    final channels = newsDeskViews(channelKind);
    expect(channels.views.map((v) => v.id), [
      'review',
      'board',
      'sources',
      'monitored',
      'archive',
      'trial',
      'platform',
      'all',
    ]);
    expect(
      DatabaseViews.parse(channels.canonicalJson).canonicalJson,
      channels.canonicalJson,
    );
    expect(newsDeskViews(newsItemKind).views.map((v) => v.id), [
      'pending',
      'board',
      'all',
    ]);
  });

  test('draft text: no header, no source article, plain, short links', () {
    const record = '''
#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "amadora-1",
  properties: ("status": "pending",),
)

A new library opens (on Monday).
\\#city \\#culture

Source: https://news.example.com/rss/articles/CBMilgFBVV95cUxON2ZVZFBua08xV2
== Source
The copied article.
''';
    expect(
      newsDraftText(record),
      'A new library opens (on Monday).\n#city #culture\n\n'
      'Source: news.example.com/…',
    );
    expect(
      newsDraftBody(record),
      'A new library opens (on Monday).\n#city #culture',
    );
    expect(newsDraftText('Just text'), 'Just text');
    expect(newsDraftBody('Just text'), 'Just text');
  });

  test(
    'a correction carries the text and can wait on a queued or skipped draft',
    () async {
      final dir = await Directory.systemTemp.createTemp('news-edit');
      addTearDown(() => dir.delete(recursive: true));
      final storage = LocalVaultStorage(dir);
      Future<NewsDecision> send(String action, {String? text, String? then}) =>
          writeNewsDecision(
            storage,
            owner: 'amadora-news',
            record: 'amadora-1',
            kind: newsItemKind,
            action: action,
            text: text,
            then: then,
          );
      await expectLater(send('edit'), throwsFormatException);
      await expectLater(send('edit', text: 'a' * 3501), throwsFormatException);
      await expectLater(
        send('edit', text: 'a', then: 'x'),
        throwsFormatException,
      );
      await expectLater(send('skip', text: 'a'), throwsFormatException);
      final edit = await send('edit', text: 'Better', then: 'queue');
      final read = await readNewsDecisions(storage, 'amadora-news');
      expect((read.single.text, read.single.then), ('Better', 'queue'));
      Map<String, NewsDecision> waiting(String status, [String? id]) =>
          waitingNewsDecisions(read, {
            'amadora-1': {'status': status, 'decision_id': ?id},
          });
      expect(waiting('skipped'), hasLength(1));
      expect(waiting('queued'), hasLength(1));
      expect(waiting('queued', edit.id), isEmpty);
      expect(waiting('pending'), hasLength(1));
      expect(waiting('pending', edit.id), isEmpty);
      expect(waiting('published'), isEmpty);
    },
  );
}
