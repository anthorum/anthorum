import 'dart:io';

import 'package:button_walk/src/review.dart';
import 'package:button_walk/src/reviewer.dart';
import 'package:button_walk/src/roles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('questions wait on the desk until a helper has answered', () async {
    final folder = Directory.systemTemp.createTempSync('desk');
    addTearDown(() => folder.deleteSync(recursive: true));
    final desk = Directory('${folder.path}/desk');
    final book = RoleBook(
      roles: [
        Role('words', checks: [Check('W-1', 'words are plain')]),
      ],
    );
    final shot = {
      'id': 's001',
      'page': 'HomeScreen',
      'platform': 'phone',
      'elements': [
        {'n': 1, 'label': 'Save', 'role': 'button', 'w': 48, 'h': 48},
      ],
    };
    Future<Asked> run() => ask(
      shots: [shot],
      pictures: folder,
      book: book,
      reviewer: DeskReviewer('sonnet', desk: desk),
      answers: Answers(File('${folder.path}/answers.jsonl')),
      log: (_) {},
    );

    final first = await run();
    expect(first.stopped, contains('1 questions wait'));
    expect(first.findings, isEmpty);
    final names = desk.listSync().map((f) => f.uri.pathSegments.last);
    final question = names.singleWhere((name) => !name.startsWith('rules-'));
    expect(File('${desk.path}/$question').readAsStringSync(), contains('Save'));

    File(
      '${desk.path}/${question.replaceAll('.md', '.json')}',
    ).writeAsStringSync('[{"check":"W-1","element":1,"evidence":"x"}]');
    final second = await run();
    expect(second.stopped, isNull);
    expect(second.findings['s001'], hasLength(1));
  });
}
