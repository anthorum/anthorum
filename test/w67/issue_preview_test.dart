import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';

void main() {
  test(
    'an issue line with only references and metadata previews as Issue (W67.A1-6)',
    () {
      const line =
          '- #tylog.ref-note("20261102-104635-openlabtwin")[openlabtwin] '
          '#metadata(("tylog-issue-status": "doing"))';
      expect(issuePreview(line), 'Issue');
    },
  );

  test('a line of two references and nothing else previews as Issue', () {
    const line =
        '- 10:44 #tylog.ref-note("p")[TyLog] #tylog.ref-note("fixit")[fixit]';
    expect(issuePreview(line), 'Issue');
  });

  test('a line with real text keeps it', () {
    const line =
        '- #tylog.ref-note("p")[TyLog] #tylog.ref-note("fixit")[fixit] i cant sync';
    expect(issuePreview(line), 'i cant sync');
  });
}
