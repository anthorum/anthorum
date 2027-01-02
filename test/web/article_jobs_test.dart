import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/article_jobs.dart';
import 'package:anthorum_ui/vault_storage.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum_article_jobs_');
    storage = LocalVaultStorage(root);
  });
  tearDown(() => root.delete(recursive: true));

  test('extracts a web URL and optional title, rejects non-web shares', () {
    final shared = SharedArticle.parse(
      'Read this\nhttps://example.org/a?q=1#b',
      title: ' A title ',
    );
    expect(shared!.url, 'https://example.org/a?q=1#b');
    expect(shared.title, 'A title');
    expect(SharedArticle.parse('plain text'), isNull);
    expect(SharedArticle.parse('file:///tmp/a'), isNull);
    expect(SharedArticle.parse('https:///'), isNull);
  });

  test(
    'writes SHA1 job contract and preserves a worker claim on re-share',
    () async {
      const url = 'https://example.org/a';
      final shared = SharedArticle.parse(url, title: 'Article')!;
      expect(
        shared.path,
        '_system/jobs/articles/${sha1.convert(utf8.encode(url))}.json',
      );
      await shared.enqueue(storage, now: DateTime.utc(2026, 10, 5, 12, 34));
      expect(jsonDecode(await storage.readText(shared.path)), {
        'url': url,
        'title': 'Article',
        'shared_at': '2026-10-05T12:34:00.000Z',
        'status': 'queued',
      });
      final processing = jsonEncode({'url': url, 'status': 'processing'});
      await storage.writeText(shared.path, processing);
      await shared.enqueue(storage);
      expect(await storage.readText(shared.path), processing);
    },
  );

  test(
    'a job that failed is asked for again, another one says its state',
    () async {
      final shared = SharedArticle.parse('https://example.org/a')!;
      expect(await shared.enqueue(storage), isNull);
      expect(await shared.enqueue(storage), 'queued');
      for (final status in ['processing', 'done']) {
        await storage.writeText(shared.path, jsonEncode({'status': status}));
        expect(await shared.enqueue(storage), status);
      }
      await storage.writeText(
        shared.path,
        jsonEncode({'status': 'failed', 'error': 'x', 'origin': 'notes/a.typ'}),
      );
      expect(await shared.enqueue(storage), isNull);
      final job = jsonDecode(await storage.readText(shared.path)) as Map;
      expect(job['status'], 'queued');
      expect(job['origin'], 'notes/a.typ');
      expect(job.containsKey('error'), isFalse);
    },
  );

  test('a broken job counts as waiting only while it is new', () async {
    final shared = SharedArticle.parse('https://example.org/a')!;
    for (final broken in ['', '{"status": ']) {
      await storage.writeText(shared.path, broken);
      expect(await shared.enqueue(storage), 'queued');
      final later = DateTime.now().add(const Duration(minutes: 2));
      expect(await shared.enqueue(storage, now: later), isNull);
      expect((await loadArticleJobs(storage)).single.url, shared.url);
    }
  });

  test('a job this device takes is finished or given back', () async {
    final shared = SharedArticle.parse('https://example.org/a')!;
    await shared.enqueue(storage, device: 'phone-a');
    expect((await loadArticleJobs(storage)).single.device, 'phone-a');

    await releaseArticleJob(storage, shared.path, reason: 'no text');
    final given = (await loadArticleJobs(storage)).single;
    expect((given.status, given.device), ('queued', null));
    expect(
      jsonDecode(await storage.readText(shared.path)),
      containsPair('app_error', 'no text'),
    );

    await finishArticleJob(storage, shared.path, notePath: 'articles/a.typ');
    expect(await loadArticleJobs(storage), isEmpty);
    expect(
      jsonDecode(await storage.readText(shared.path)),
      allOf(
        containsPair('status', 'done'),
        containsPair('note_path', 'articles/a.typ'),
        containsPair('url', 'https://example.org/a'),
      ),
    );
  });

  test(
    'loads only pending jobs, tolerates incomplete or invalid JSON',
    () async {
      for (final status in ['queued', 'processing', 'done', 'error']) {
        await storage.writeText(
          '_system/jobs/articles/$status.json',
          jsonEncode({'url': 'https://example.org/$status', 'status': status}),
        );
      }
      await storage.writeText('_system/jobs/articles/broken.json', '{');
      await storage.writeText(
        '_system/jobs/articles/bad.json',
        '{"status":"queued","url":42}',
      );
      expect((await loadArticleJobs(storage)).map((job) => job.status), [
        'processing',
        'queued',
      ]);
      await storage.writeText(
        '_system/jobs/articles/queued.json',
        '{"url":"https://example.org/queued","status":"done"}',
      );
      expect((await loadArticleJobs(storage)).map((job) => job.status), [
        'processing',
      ]);
    },
  );

  test('the signs of a sentence are not part of a link', () {
    String? url(String text) => SharedArticle.parse(text)?.url;
    expect(url('see https://x.example/a).'), 'https://x.example/a');
    expect(url('"https://x.example/a", he said'), 'https://x.example/a');
    expect(url('https://x.example/A_(b)'), 'https://x.example/A_(b)');
    expect(url('(https://x.example/A_(b))'), 'https://x.example/A_(b)');
    expect(url('https://x.example/?q=1'), 'https://x.example/?q=1');
  });

  test('a job queued before with such a sign is still shown', () async {
    await storage.writeText(
      '_system/jobs/articles/old.json',
      '{"url":"https://x.example/a).","status":"queued"}',
    );
    expect(
      (await loadArticleJobs(storage)).single.url,
      'https://x.example/a).',
    );
  });
}
