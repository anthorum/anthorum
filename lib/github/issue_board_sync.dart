import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/github_client.dart';

/// The columns a GitHub issue can stand in.
const githubIssueColumns = ['todo', 'doing', 'done'];

/// The column of an issue GitHub answered with: closed is done, the label
/// `doing` is doing.
String githubIssueColumn(Map<String, dynamic> issue) =>
    issue['state'] == 'closed'
    ? 'done'
    : githubIssueLabels(issue).contains('doing')
    ? 'doing'
    : 'todo';

List<String> githubIssueLabels(Map<String, dynamic> issue) => [
  for (final label in issue['labels'] as List? ?? const [])
    if (label is Map && label['name'] is String) label['name'] as String,
];

/// How a move on GitHub ended.
class IssueMove {
  const IssueMove({
    this.column,
    this.issue,
    this.rows,
    this.changedBefore = false,
    this.error,
    this._id,
  });

  /// Where the issue stands on GitHub now; null when GitHub did not answer.
  final String? column;

  /// The issue as GitHub gave it after the move.
  final Map<String, dynamic>? issue;

  /// All the issues of the repository, when they had to be read.
  final List<Map<String, dynamic>>? rows;

  /// The issue had moved on GitHub already, so nothing was sent.
  final bool changedBefore;

  /// Why the move failed or could not be checked.
  final Object? error;
  final String? _id;
}

/// What [IssueBoardSync.sync] could not read.
typedef UnreadIssues = ({List<int> numbers, Object error, StackTrace stack});

/// Moves the issues of a board on GitHub and brings their state back. GitHub
/// wins every conflict. Each move is noted in the vault as sent and then as
/// seen, so one that was interrupted is found at the next sync.
class IssueBoardSync {
  const IssueBoardSync({
    required this.storage,
    required this.connect,
    required this.mutateNote,
  });

  final VaultStorage storage;

  /// Null without a GitHub connection: only lines without an issue move then.
  final Future<GitHubClient> Function()? connect;
  final Future<bool> Function(String path, String Function(String)) mutateNote;

  static const _repositoryMove = 'repository-issue-move';
  static const _linkedMove = 'linked-issue-move';

  /// Moves an issue the board shows from its repository.
  Future<IssueMove> moveRemote(
    String repo,
    Map<String, dynamic> shown,
    String column,
  ) async {
    final number = (shown['number'] as num).toInt();
    final move = await _move(
      repo,
      number,
      from: githubIssueColumn(shown),
      to: column,
      source: _repositoryMove,
    );
    await _seen(repo, number, move, _repositoryMove);
    return move;
  }

  /// Moves an issue line of a note, and with a [repo] its GitHub issue first.
  /// The line then says what GitHub says. Null without a GitHub issue.
  Future<IssueMove?> moveLinked(
    IssueRef issue,
    String? repo,
    String column,
  ) async {
    final number = issue.githubNumber;
    if (number == null) {
      await _setStatus(issue, column);
      return null;
    }
    if (repo == null ||
        connect == null ||
        !githubIssueColumns.contains(column)) {
      throw StateError(
        'GitHub issue requires a connection and a supported column',
      );
    }
    final move = await _move(
      repo,
      number,
      from: issue.status,
      to: column,
      source: _linkedMove,
    );
    if (move.column case final column?) await _setStatus(issue, column);
    await _seen(repo, number, move, _linkedMove);
    return move;
  }

  Future<void> _setStatus(IssueRef issue, String column) async {
    if (!await mutateNote(
      issue.notePath,
      (source) => setIssueStatus(source, issue, column),
    )) {
      throw StateError('Issue could not be saved');
    }
  }

  Future<IssueMove> _move(
    String repo,
    int number, {
    required String from,
    required String to,
    required String source,
  }) async {
    final client = await connect!();
    final before = await client.issue(repo, number);
    final current = githubIssueColumn(before);
    if (current != from) {
      await _conflict(repo, number, current, 'attempted $to from $from');
      return IssueMove(column: current, issue: before, changedBefore: true);
    }
    final id = DateTime.now().toUtc().microsecondsSinceEpoch.toString();
    await _note(repo, number, id, 'sent', to, source);
    var updated = false;
    try {
      await client.updateIssueColumn(
        repo,
        number,
        to,
        githubIssueLabels(before),
        currentColumn: current,
      );
      updated = true;
      final actual = await client.issue(repo, number);
      final column = githubIssueColumn(actual);
      if (column != to) {
        await _conflict(
          repo,
          number,
          column,
          'attempted $to; status changed during move',
        );
      }
      return IssueMove(column: column, issue: actual, id: id);
    } catch (error) {
      Map<String, dynamic> actual;
      List<Map<String, dynamic>>? rows;
      try {
        actual = await client.issue(repo, number);
      } catch (_) {
        try {
          rows = await client.repositoryIssues(repo);
          actual = rows.firstWhere((row) => row['number'] == number);
        } catch (_) {
          await _conflict(
            repo,
            number,
            'unknown',
            'move to $to could not be reconciled: $error; '
                'remote status unknown',
          );
          return IssueMove(error: error);
        }
      }
      final column = githubIssueColumn(actual);
      await _conflict(
        repo,
        number,
        column,
        updated
            ? 'move to $to could not be verified individually: $error'
            : 'move to $to failed: $error',
      );
      return IssueMove(
        column: column,
        issue: actual,
        rows: rows,
        error: error,
        id: id,
      );
    }
  }

  /// Brings the state of GitHub to the board: the issues of [repo] go to
  /// [onRows], and the [linked] lines take the status their issue has. One
  /// issue that cannot be read does not stop the others.
  Future<UnreadIssues?> sync({
    required String? repo,
    required List<(IssueRef, String repo)> linked,
    required void Function(List<Map<String, dynamic>> rows) onRows,
  }) async {
    final client = await connect!();
    if (repo != null) {
      final rows = await client.repositoryIssues(repo);
      await _reconcile(repo, _repositoryMove, {
        for (final row in rows)
          if (row['number'] case final num number)
            number.toInt(): githubIssueColumn(row),
      });
      onRows(rows);
    }
    final unread = <int>[];
    (Object, StackTrace)? firstError;
    for (final (issue, repo) in linked) {
      final number = issue.githubNumber!;
      Map<String, dynamic>? remote;
      try {
        remote = await client.issue(repo, number);
      } catch (error, stack) {
        try {
          remote = (await client.repositoryIssues(
            repo,
          )).where((row) => row['number'] == number).firstOrNull;
        } catch (_) {
          // The first error says it already.
        }
        if (remote == null) {
          unread.add(number);
          firstError ??= (error, stack);
          continue;
        }
      }
      final column = githubIssueColumn(remote);
      if (column != issue.status) {
        await _setStatus(issue, column);
        await _conflict(repo, number, column, 'local status ${issue.status}');
      }
      await _reconcile(repo, _linkedMove, {number: column});
    }
    return switch (firstError) {
      (final error, final stack) => (
        numbers: unread,
        error: error,
        stack: stack,
      ),
      null => null,
    };
  }

  /// Notes the end of the moves of [source] that were sent and never seen,
  /// for the issues whose column on GitHub is in [columns].
  Future<void> _reconcile(
    String repo,
    String source,
    Map<int, String> columns,
  ) async {
    const path = '$decisionsDir/github.jsonl';
    if (!await storage.exists(path)) return;
    final pending = <String, Decision>{};
    for (final decision in Decision.parseLog(await storage.readText(path))) {
      if (decision.source != source ||
          !decision.item.startsWith('$repo#') ||
          decision.context == null) {
        continue;
      }
      final key = '${decision.item}:${decision.context}';
      if (decision.action == 'sent') pending[key] = decision;
      if (decision.action == 'seen') pending.remove(key);
    }
    for (final move in pending.values) {
      final number = int.tryParse(move.item.substring(repo.length + 1));
      final column = columns[number];
      if (number == null || column == null) continue;
      await _conflict(
        repo,
        number,
        column,
        'interrupted move to ${move.target}; reconciled on board refresh',
      );
      await _note(repo, number, move.context!, 'seen', column, source);
    }
  }

  Future<void> _seen(
    String repo,
    int number,
    IssueMove move,
    String source,
  ) async {
    if ((move._id, move.column) case (final id?, final column?)) {
      await _note(repo, number, id, 'seen', column, source);
    }
  }

  Future<void> _conflict(
    String repo,
    int number,
    String target,
    String detail,
  ) => _append(
    '$repo#$number',
    source: 'issue',
    action: 'seen',
    target: target,
    context:
        'GitHub conflict: $detail${target == 'unknown' ? '' : '; GitHub won'}',
  );

  Future<void> _note(
    String repo,
    int number,
    String id,
    String action,
    String column,
    String source,
  ) => _append(
    '$repo#$number',
    source: source,
    action: action,
    target: column,
    context: id,
  );

  Future<void> _append(
    String item, {
    required String source,
    required String action,
    required String target,
    required String context,
  }) => appendDecisions(storage, 'github', [
    Decision(
      at: DateTime.now().toIso8601String(),
      device: 'github',
      item: item,
      source: source,
      action: action,
      target: target,
      context: context,
    ),
  ]);
}
