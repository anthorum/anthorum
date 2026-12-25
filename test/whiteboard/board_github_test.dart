import 'dart:io';

import 'package:anthorum/github/github_client.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('board-gh'));
  tearDown(() => deleteTempDir(dir));

  const plain = NoteRef(
    id: 'p',
    path: 'p.typ',
    title: 'Garden',
    kind: 'project',
    outgoingLinks: [],
  );
  const onGithub = NoteRef(
    id: 'p',
    path: 'p.typ',
    title: 'Garden',
    kind: 'project',
    outgoingLinks: [],
    properties: {'github': 'owner/repo'},
  );

  IssueRef issue(int number) => IssueRef(
    notePath: 'log$number.typ',
    line: 1,
    text: '- #tylog.ref-note("p")[P] fixit broken $number',
    projectId: 'p',
    marker: 'fixit',
    status: 'todo',
    githubNumber: number,
  );

  Future<List<String>> show(
    WidgetTester tester,
    NoteRef page, {
    List<IssueRef> issues = const [],
    bool githubTools = false,
  }) async {
    final changed = <String>[];
    final index = VaultIndex(
      notesByPath: {'p.typ': page},
      backlinksByTarget: const {},
      issues: issues,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: EntityBoard(
          entity: page,
          vault: Vault(dir),
          index: index,
          setStatus: (_, _) async {},
          mutateNote: (path, _) async {
            changed.add(path);
            return true;
          },
          refreshIndex: () async => index,
          githubClient: () async => _OneMissing(),
          githubTools: githubTools,
        ),
      ),
    );
    await settleUntil(tester, () => find.text('To do').evaluate().isNotEmpty);
    return changed;
  }

  testWidgets('a board without GitHub has no GitHub buttons', (tester) async {
    await show(tester, plain);
    expect(find.byTooltip('Sync with GitHub'), findsNothing);
    expect(find.byTooltip('GitHub repository'), findsNothing);
    await show(tester, plain, githubTools: true);
    expect(find.byTooltip('Sync with GitHub'), findsOneWidget);
  });

  testWidgets('an issue that cannot be read does not stop the next ones', (
    tester,
  ) async {
    final changed = await show(tester, onGithub, issues: [issue(1), issue(2)]);
    await settleUntil(tester, () => changed.isNotEmpty);
    expect(changed, ['log2.typ']);
    await settleUntil(
      tester,
      () => find.textContaining('Could not read #1').evaluate().isNotEmpty,
    );
    expect(find.textContaining('Could not read #1 on GitHub'), findsOneWidget);
    expect(find.byTooltip('Sync with GitHub'), findsOneWidget);
  });
}

/// Issue 1 is gone; issue 2 was closed.
class _OneMissing extends GitHubClient {
  @override
  Future<Map<String, dynamic>> issue(String repo, int number) async =>
      number == 1
      ? throw StateError('404')
      : {'number': number, 'state': 'closed', 'labels': <Object>[]};

  @override
  Future<List<Map<String, dynamic>>> repositoryIssues(String repo) async => [];
}
