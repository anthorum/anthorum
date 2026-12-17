import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/github/github_client.dart';
import 'package:anthorum/github/send_issue.dart';
import 'package:anthorum_core/anthorum_core.dart';

// SC.5b (ADR 0005): a line marked @done closes its GitHub issue, only from the
// line menu and only while GitHub still shows it open.
class FakeGithub extends GitHubClient {
  FakeGithub(this.state);
  String state;
  final closed = <int>[];
  @override
  Future<Map<String, dynamic>> issue(String repo, int number) async => {
    'number': number,
    'state': state,
  };
  @override
  Future<Map<String, dynamic>> closeIssue(String repo, int number) async {
    closed.add(number);
    state = 'closed';
    return {'number': number, 'state': 'closed'};
  }
}

void main() {
  const done = IssueRef(
    notePath: 'daily/2026/12/2026-12-11.typ',
    line: 1,
    text: '- Anthorum @fixit crash @done',
    projectId: 'tylog',
    marker: 'fixit',
    status: 'done',
    githubNumber: 12,
  );

  test('closes an open issue once', () async {
    final client = FakeGithub('open');
    expect(
      await closeIssueOnGithub(
        issue: done,
        repo: 'a/b',
        githubClient: () async => client,
      ),
      'Closed #12 on GitHub',
    );
    expect(
      await closeIssueOnGithub(
        issue: done,
        repo: 'a/b',
        githubClient: () async => client,
      ),
      'Issue #12 is already closed',
    );
    expect(client.closed, [12]);
  });

  test('not done or not sent: nothing on GitHub', () async {
    final client = FakeGithub('open');
    for (final issue in [
      const IssueRef(
        notePath: 'n.typ',
        line: 1,
        text: 'x',
        projectId: 'p',
        marker: 'fixit',
        githubNumber: 3,
      ),
      const IssueRef(
        notePath: 'n.typ',
        line: 1,
        text: 'x',
        projectId: 'p',
        marker: 'fixit',
        status: 'done',
      ),
    ]) {
      expect(
        await closeIssueOnGithub(
          issue: issue,
          repo: 'a/b',
          githubClient: () async => client,
        ),
        'This line has no GitHub issue to close',
      );
    }
    expect(client.closed, isEmpty);
  });
}
