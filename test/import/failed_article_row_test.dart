import 'package:anthorum/processing_jobs.dart';
import 'package:anthorum/widgets/failed_article_row.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';

class _Storage extends MemoryVaultStorage {
  var refuse = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (refuse) throw StateError('refused');
    await super.writeBytes(path, bytes);
  }
}

void main() {
  testWidgets('Retry says so when it fails', (tester) async {
    final storage = _Storage();
    await storage.createDirectory('_system/jobs/articles');
    await storage.writeText(
      '_system/jobs/articles/a.json',
      '{"url":"https://x.example/a","status":"failed"}',
    );
    final jobs = ProcessingJobs();
    addTearDown(jobs.dispose);
    final job = ProcessingJob('_system/jobs/articles/a.json', 'articles', {
      'url': 'https://x.example/a',
      'status': 'failed',
    });
    jobs
      ..storage = storage
      ..jobs = [job];
    storage.refuse = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FailedArticleRow(jobs: jobs, job: job),
        ),
      ),
    );
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Could not try the link again.'), findsOneWidget);
  });
}
