// W62.I4b (#45): sync and index failures appear in Problems with a fix.
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/knowledge_screen.dart';

void main() {
  test('a sync error and a failed index refresh become fixable rows', () {
    final rows = appStateProblems(
      syncError: 'Nextcloud is unreachable',
      status: 'Index refresh failed: disk full',
    );
    expect(rows.map((p) => p.code), ['app-sync-failed', 'app-index-failed']);
    expect(rows.first.message, 'Nextcloud is unreachable');
    for (final row in rows) {
      expect(KnowledgeScreen.fixableCodes, contains(row.code));
    }
  });

  test('a healthy app adds nothing', () {
    expect(
      appStateProblems(syncError: null, status: 'Indexed · 3 notes'),
      isEmpty,
    );
    expect(appStateProblems(syncError: '', status: null), isEmpty);
  });
}
