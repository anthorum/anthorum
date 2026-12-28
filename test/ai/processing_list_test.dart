import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/audio/processing_policy.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/processing_jobs.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/incoming/processing_list.dart';
import 'package:anthorum/widgets/ai_processing_settings.dart';
import 'package:anthorum_core/storage.dart';

Future<void> _emptyStartup() async {}

class _Storage extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  final files = <String, String>{};
  bool unreadable = false;
  bool writeFails = false;
  Completer<void>? readGate;

  void job(String kind, String name, Map<String, Object?> data) =>
      files['_system/jobs/$kind/$name.json'] = jsonEncode(data);

  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) ||
      files.keys.any((key) => key.startsWith('$path/'));

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    if (unreadable) throw StateError('Folder unavailable');
    final prefix = path.isEmpty ? '' : '$path/';
    final entries = <String, VaultStorageEntry>{};
    for (final file in files.keys.where((file) => file.startsWith(prefix))) {
      final tail = file.substring(prefix.length);
      final child = recursive ? tail : tail.split('/').first;
      entries['$prefix$child'] = VaultStorageEntry(
        path: '$prefix$child',
        isDirectory: !recursive && tail.contains('/'),
      );
    }
    return entries.values.toList();
  }

  @override
  Future<String> readText(String path) async {
    await readGate?.future;
    return files[path]!;
  }

  @override
  Future<void> writeText(String path, String value) async {
    if (writeFails) throw StateError('Write unavailable');
    files[path] = value;
  }
}

/// The failed jobs as "Asks you" shows them, then the others as "Did by
/// itself" does.
Widget _screen(ProcessingJobs jobs, {ValueChanged<String>? onQueued}) {
  Widget card(ProcessingJob job) => ProcessingJobCard(
    job: job,
    jobs: jobs,
    onQueued: onQueued ?? (_) {},
    titleForPath: (path) => path == 'notes/audio.typ' ? 'Interview' : null,
  );
  return MaterialApp(
    home: Scaffold(
      body: ListenableBuilder(
        listenable: jobs,
        builder: (context, _) => CustomScrollView(
          slivers: [
            SliverList.list(
              children: [for (final job in sortedJobs(jobs).failed) card(job)],
            ),
            ProcessingList(jobs: jobs, job: card),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('lists all statuses, times, errors and discovered job kinds', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final finishedAt = DateTime.now()
        .subtract(const Duration(hours: 2))
        .toUtc()
        .toIso8601String();
    final storage = _Storage()
      ..job('articles', 'a', {
        'title': 'Shared article',
        'url': 'https://example.org',
        'status': 'queued',
        'shared_at': '2026-11-01T10:00:00Z',
      })
      ..job('transcripts', 'b', {
        'note': 'notes/audio.typ',
        'audio': 'assets/audio.m4a',
        'status': 'processing',
        'requested_at': '2026-11-01T11:00:00Z',
        'processing_at': '2026-11-01T11:01:00Z',
      })
      ..job('translations', 'c', {
        'note': 'notes/audio.typ',
        'target': 'en',
        'status': 'done',
        'finished_at': finishedAt,
      })
      ..job('screenshots', 'd', {
        'title': 'Screenshot',
        'status': 'failed',
        'error': 'OCR server unavailable',
        'opaque_worker_data': {'version': 2},
      });
    storage.files['_system/jobs/articles/broken.json'] = '{';
    storage.files['_system/jobs/process-now.json'] = '{}';
    storage.files['_system/jobs/articles/invalid.json'] = '{"status":42}';
    storage.files['_system/jobs/articles/array.json'] = '[]';
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    await tester.pumpWidget(_screen(jobs));
    expect(jobs.jobs, hasLength(4));
    expect(jobs.jobs.last.data['opaque_worker_data'], {'version': 2});
    expect(find.text('Shared article'), findsOneWidget);
    expect(find.text('Interview'), findsNWidgets(2));
    expect(find.text('Article · Queued'), findsOneWidget);
    expect(find.text('Transcription · Processing'), findsOneWidget);
    expect(find.text('Translation · EN · Done'), findsOneWidget);
    expect(find.text('screenshots · Failed'), findsOneWidget);
    expect(find.text('OCR server unavailable'), findsNothing);
    expect(
      find.text('Added: ${shortStamp('2026-11-01T10:00:00Z')}'),
      findsOneWidget,
    );
    expect(
      find.text('Requested: ${shortStamp('2026-11-01T11:00:00Z')}'),
      findsOneWidget,
    );
    expect(
      find.text('Started: ${shortStamp('2026-11-01T11:01:00Z')}'),
      findsOneWidget,
    );
    expect(find.text('Finished: ${shortStamp(finishedAt)}'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('failure reasons map worker codes and preserve legacy errors', () {
    const reasons = {
      'llm_error': 'AI model did not answer',
      'parse_error': 'nothing readable on the page',
      'empty_content': 'page was empty',
      'not_found': 'page not found (404)',
      'blocked': 'site blocked the fetch (login, captcha or rate limit)',
      'timeout': 'site timed out',
      'network_error': 'network error',
      'invalid_url': 'not a valid link',
      'unknown': 'the computer could not finish it',
      'worker_Exception': 'the computer could not finish it',
    };
    for (final entry in reasons.entries) {
      expect(
        ProcessingJob('', 'articles', {
          'status': 'error',
          'reason': entry.key,
        }).failureReason,
        entry.value,
      );
    }
    expect(
      ProcessingJob('', 'transcripts', {
        'status': 'failed',
        'error': 'legacy',
      }).failureReason,
      'the computer could not finish it',
    );
  });

  testWidgets('article error is shown and can be retried', (tester) async {
    final storage = _Storage()
      ..job('articles', 'error', {
        'status': 'error',
        'url': 'https://example.org/article',
        'reason': 'blocked',
        'shared_at': DateTime.now().toUtc().toIso8601String(),
      });
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    await tester.pumpWidget(_screen(jobs));
    expect(find.text('https://example.org/article'), findsOneWidget);
    expect(find.text('Article · Failed'), findsOneWidget);
    expect(
      find.text('site blocked the fetch (login, captcha or rate limit)'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    await tester.pumpAndSettle();
    final data =
        jsonDecode(storage.files['_system/jobs/articles/error.json']!) as Map;
    expect(data['status'], 'queued');
    expect(data.containsKey('reason'), isFalse);
  });

  testWidgets('failure details show only for failures and ignore wrong types', (
    tester,
  ) async {
    final storage = _Storage()
      ..job('articles', 'details', {
        'status': 'failed',
        'reason': 'blocked',
        'http_status': 503,
        'message': 'Origin is temporarily unavailable',
      })
      ..job('articles', 'wrong_types', {
        'status': 'error',
        'http_status': '503',
        'message': 42,
      })
      ..job('articles', 'done', {
        'status': 'done',
        'http_status': 200,
        'message': 'Completed',
      });
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    await tester.pumpWidget(_screen(jobs));
    expect(find.textContaining('HTTP 503'), findsNothing);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('HTTP 503'), findsOneWidget);
    expect(
      find.textContaining('Origin is temporarily unavailable'),
      findsOneWidget,
    );
    expect(find.text('HTTP 200'), findsNothing);
    expect(find.text('Completed'), findsNothing);
    expect(find.text('503'), findsNothing);
    expect(find.text('42'), findsNothing);
  });

  for (final kind in ['transcripts', 'translations', 'articles']) {
    testWidgets('Retry preserves the $kind worker payload and queues it', (
      tester,
    ) async {
      final finishedAt = DateTime.now().toUtc().toIso8601String();
      final storage = _Storage()
        ..job(kind, 'a', {
          'status': 'failed',
          'audio': 'assets/audio.m4a',
          'note': 'notes/audio.typ',
          'url': 'https://example.org',
          'origin': 'daily/today.typ',
          'target': 'pt',
          'source_lang': 'en',
          'source_langs': ['en', 'ru'],
          'engine': 'v2',
          'custom': {'keep': true},
          'error': 'Worker failed',
          'http_status': 502,
          'message': 'Gateway failed',
          'processing_at': finishedAt,
          'finished_at': finishedAt,
        });
      final jobs = ProcessingJobs();
      addTearDown(jobs.dispose);
      await jobs.refresh(storage);
      final path = jobs.jobs.single.path;
      final before = jsonDecode(storage.files[path]!) as Map;
      String? queuedPath;
      await tester.pumpWidget(
        _screen(jobs, onQueued: (path) => queuedPath = path),
      );
      await tester.tap(find.widgetWithText(TextButton, 'Retry'));
      await tester.pumpAndSettle();
      final after = jsonDecode(storage.files[path]!) as Map;
      expect(queuedPath, path);
      expect(after['status'], 'queued');
      final timestamp = kind == 'articles' ? 'shared_at' : 'requested_at';
      expect(DateTime.tryParse(after[timestamp] as String), isNotNull);
      for (final key in [
        'audio',
        'note',
        'url',
        'origin',
        'target',
        'source_lang',
        'source_langs',
        'engine',
        'custom',
      ]) {
        expect(after[key], before[key]);
      }
      expect(after.containsKey('error'), isFalse);
      expect(after.containsKey('http_status'), isFalse);
      expect(after.containsKey('message'), isFalse);
      expect(after.containsKey('finished_at'), isFalse);
      expect(after.containsKey('processing_at'), isFalse);
      expect(jobs.activeCount, 1);
      expect(find.text('Queued again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Retry re-reads status and preserves a worker claim', (
    tester,
  ) async {
    final storage = _Storage()..job('transcripts', 'a', {'status': 'failed'});
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    await tester.pumpWidget(_screen(jobs));
    storage.job('transcripts', 'a', {'status': 'processing', 'engine': 'v2'});
    final before = Map.of(storage.files);
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    await tester.pumpAndSettle();
    expect(storage.files, before);
    expect(find.text('Transcription · Processing'), findsOneWidget);
    expect(find.text('Queued — see Incoming'), findsNothing);
  });

  test('orders processing, queued, then finished newest first', () async {
    String iso(Duration ago) =>
        DateTime.now().subtract(ago).toUtc().toIso8601String();
    final storage = _Storage()
      ..job('articles', 'done_old', {
        'title': 'done old',
        'status': 'done',
        'finished_at': iso(const Duration(days: 9)),
      })
      ..job('articles', 'failed_new', {
        'title': 'failed new',
        'status': 'failed',
        'finished_at': iso(const Duration(hours: 1)),
      })
      ..job('articles', 'queued_old', {
        'title': 'queued old',
        'status': 'queued',
        'shared_at': iso(const Duration(hours: 5)),
      })
      ..job('articles', 'queued_new', {
        'title': 'queued new',
        'status': 'queued',
        'shared_at': iso(const Duration(minutes: 5)),
      })
      ..job('articles', 'running', {
        'title': 'running',
        'status': 'processing',
        'processing_at': iso(const Duration(days: 30)),
      })
      ..job('articles', 'done_new', {
        'title': 'done new',
        'status': 'done',
        'finished_at': iso(const Duration(hours: 3)),
      });
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    expect(jobs.jobs.map((job) => job.title).toList(), [
      'running',
      'queued new',
      'queued old',
      'failed new',
      'done new',
      'done old',
    ]);
  });

  testWidgets('finished jobs older than 3 days fold under Older (N)', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String iso(Duration ago) =>
        DateTime.now().subtract(ago).toUtc().toIso8601String();
    final storage = _Storage()
      ..job('articles', 'live', {
        'title': 'Live queued',
        'status': 'queued',
        'shared_at': iso(const Duration(minutes: 1)),
      })
      ..job('articles', 'recent', {
        'title': 'Recent done',
        'status': 'done',
        'finished_at': iso(const Duration(days: 1)),
      })
      ..job('articles', 'stale_failed', {
        'title': 'Stale failed',
        'status': 'failed',
        'error': 'Old worker error',
        'finished_at': iso(const Duration(days: 5)),
      })
      ..job('articles', 'stale_done', {
        'title': 'Stale done',
        'status': 'done',
        'finished_at': iso(const Duration(days: 10)),
      });
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    await tester.pumpWidget(_screen(jobs));
    expect(find.text('Live queued'), findsOneWidget);
    expect(find.text('Recent done'), findsOneWidget);
    expect(find.text('Older (2)'), findsOneWidget);
    expect(find.text('Stale failed'), findsNothing);
    expect(find.text('Stale done'), findsNothing);
    await tester.tap(find.text('Older (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Stale failed'), findsOneWidget);
    expect(find.text('Stale done'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('read failure and recovery', (tester) async {
    final storage = _Storage();
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    await tester.pumpWidget(_screen(jobs));
    storage.job('articles', 'a', {'status': 'queued'});
    storage.unreadable = true;
    await jobs.refresh(storage);
    await tester.pumpAndSettle();
    expect(find.text('Could not read jobs'), findsOneWidget);
    storage.unreadable = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Article · Queued'), findsOneWidget);
  });

  testWidgets('failed retry keeps the job and offers Retry again', (
    tester,
  ) async {
    final storage = _Storage()..job('transcripts', 'a', {'status': 'failed'});
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    await tester.pumpWidget(_screen(jobs));
    storage.writeFails = true;
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not start it again'), findsOneWidget);
    expect(find.text('Transcription · Failed'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Retry'))
          .onPressed,
      isNotNull,
    );
    expect(jobs.activeCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Process now offers to open Incoming', (tester) async {
    var requested = false;
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiProcessingSettings(
              section: AiSettingsSection.audio,
              read: () async => const AudioPolicy(),
              write: (_) async {},
              processNow: () async => requested = true,
              onOpenProcessing: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Process now'));
    await tester.tap(find.text('Process now'));
    await tester.pumpAndSettle();
    expect(requested, isTrue);
    expect(find.text('Queued — see Incoming'), findsOneWidget);
    await tester.tap(find.widgetWithText(SnackBarAction, 'Incoming'));
    expect(opened, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the Queued message goes away by itself', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showProcessingQueued(context, () {}),
              child: const Text('Save'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Queued — see Incoming'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Queued — see Incoming'), findsNothing);
  });

  testWidgets('badge counts active jobs and disappears when jobs finish', (
    tester,
  ) async {
    final storage = _Storage()
      ..job('articles', 'a', {'status': 'queued'})
      ..job('transcripts', 'b', {'status': 'processing'})
      ..job('translations', 'c', {'status': 'failed'});
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(storage);
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProcessingBadge(jobs: jobs, onOpen: () => opened = true),
        ),
      ),
    );
    expect(find.byTooltip('Processing · 2'), findsOneWidget);
    await tester.tap(find.byType(IconButton));
    expect(opened, isTrue);
    storage.job('articles', 'a', {'status': 'done'});
    storage.job('transcripts', 'b', {'status': 'done'});
    await jobs.refresh(storage);
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsNothing);
  });

  test('a stale load cannot replace the next vault snapshot', () async {
    final first = _Storage()..job('articles', 'a', {'status': 'queued'});
    final second = _Storage()..job('transcripts', 'b', {'status': 'failed'});
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    first.readGate = Completer<void>();
    final pending = jobs.refresh(first);
    await jobs.refresh(second);
    first.readGate!.complete();
    await pending;
    expect(jobs.jobs.single.kind, 'transcripts');
    expect(jobs.activeCount, 0);
  });

  test('a stale Retry cannot write the next vault', () async {
    final first = _Storage()..job('transcripts', 'a', {'status': 'failed'});
    final second = _Storage()..job('transcripts', 'a', {'status': 'failed'});
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    await jobs.refresh(first);
    final oldJob = jobs.jobs.single;
    await jobs.refresh(second);
    final before = Map.of(second.files);
    expect(await jobs.retry(oldJob), isFalse);
    expect(second.files, before);
  });

  testWidgets('the badge opens Did by itself; sync revisions refresh it', (
    tester,
  ) async {
    final storage = _Storage()
      ..job('articles', 'a', {'title': 'Shared article', 'status': 'queued'});
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.index = const VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Processing · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Article · Queued'), findsOneWidget);
    storage.job('articles', 'a', {
      'title': 'Shared article',
      'status': 'processing',
    });
    home.workspace.syncing = true;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Article · Processing'), findsOneWidget);
    storage.job('articles', 'a', {'title': 'Shared article', 'status': 'done'});
    home.workspace.syncing = false;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Article · Done'), findsOneWidget);
    storage.job('transcripts', 'b', {'title': 'Recording', 'status': 'failed'});
    home.workspace.indexRevision++;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Article · Done'), findsOneWidget);
    // One that failed waits for an answer.
    expect(find.text('Transcription · Failed'), findsNothing);
    await tester.tap(find.text('Asks you 1'));
    await tester.pumpAndSettle();
    expect(find.text('Transcription · Failed'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Processing · 1'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
