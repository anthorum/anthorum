import 'dart:convert';

/// What a Claude Code session transcript (JSONL) says about logging.
class SessionTranscript {
  const SessionTranscript({
    required this.start,
    required this.logged,
    required this.model,
    required this.prs,
    this.loggedNotes = const [],
  });

  /// The first timestamp in the transcript, if any.
  final DateTime? start;

  /// Whether a `save_conversation` call of the agent itself succeeded. One that
  /// failed, or was cut off before its result, logged nothing.
  final bool logged;

  /// The last model that answered, if the transcript names one.
  final String? model;

  /// Pull request links the agent wrote in its own replies, in order.
  final List<String> prs;

  /// Vault paths of the notes the agent's own `save_conversation` calls
  /// wrote (from their results), in order.
  final List<String> loggedNotes;
}

/// One commit made during the session.
typedef SessionCommit = ({String hash, String subject, String body});

final _prLink = RegExp(r'https://github\.com/[\w.-]+/[\w.-]+/pull/\d+');

/// Reads a Claude Code transcript. Unreadable lines are skipped: a log entry
/// is best effort and must never fail the end of a session.
SessionTranscript readSessionTranscript(String jsonl) {
  DateTime? start;
  String? model;
  var logged = false;
  final prs = <String>[];
  final saveCalls = <String>{};
  final loggedNotes = <String>[];
  for (final line in const LineSplitter().convert(jsonl)) {
    Object? entry;
    try {
      entry = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (entry is! Map) continue;
    final stamp = entry['timestamp'];
    if (start == null && stamp is String) start = DateTime.tryParse(stamp);
    final message = entry['message'];
    if (message is! Map) continue;
    if (message['role'] == 'assistant' && message['model'] is String) {
      final name = message['model'] as String;
      if (!name.startsWith('<')) model = name;
    }
    final content = message['content'];
    if (content is! List) continue;
    for (final block in content) {
      if (block is! Map) continue;
      final name = block['name'];
      if (block['type'] == 'tool_use' &&
          name is String &&
          name.endsWith('save_conversation')) {
        if (block['id'] is String) saveCalls.add(block['id'] as String);
      }
      if (block['type'] == 'tool_result' &&
          saveCalls.contains(block['tool_use_id']) &&
          block['is_error'] != true) {
        logged = true;
        final path = _savedNotePath(block['content']);
        if (path != null && !loggedNotes.contains(path)) loggedNotes.add(path);
      }
      if (message['role'] == 'assistant' &&
          block['type'] == 'text' &&
          block['text'] is String) {
        for (final match in _prLink.allMatches(block['text'] as String)) {
          if (!prs.contains(match[0])) prs.add(match[0]!);
        }
      }
    }
  }
  return SessionTranscript(
    start: start,
    logged: logged,
    model: model,
    prs: prs,
    loggedNotes: loggedNotes,
  );
}

/// The `path` of a `save_conversation` result (`{"path": "notes/…", …}`),
/// given as a string or as text blocks.
String? _savedNotePath(Object? content) {
  final texts = <String>[
    if (content is String) content,
    if (content is List)
      for (final part in content)
        if (part is Map && part['text'] is String) part['text'] as String,
  ];
  for (final text in texts) {
    Object? value;
    try {
      value = jsonDecode(text);
    } on FormatException {
      continue;
    }
    if (value is Map && value['path'] is String) return value['path'] as String;
  }
  return null;
}

/// Whether [path] is a note `save_conversation` writes: `notes/<name>.typ`,
/// one level deep, no parent steps.
bool isWorkLogNotePath(String path) =>
    RegExp(r'^notes/[^/\\]+\.typ$').hasMatch(path) &&
    !path.split('/').contains('..');

/// Pull request links in [value], an existing `prs` property.
List<String> workLogLinks(Object? value) => [
  if (value is String && value.isNotEmpty) value,
  if (value is List)
    for (final item in value)
      if (item is String && item.isNotEmpty) item,
];

// Words that point at someone's private life. A line holding one is left out
// of an automatic entry: the log is for a thesis and others may read it.
final _private = RegExp(
  r'\b(wife|husband|son|daughter|mother|father|mom|mum|dad|brother|sister|'
  r'family|grandma|grandpa|girlfriend|boyfriend|partner)\b',
  caseSensitive: false,
);

/// A short work-log entry for a session whose agent did not log itself, or
/// null when the session made no commits and named no pull request.
({String title, String summary})? buildSessionLog({
  required String repo,
  required List<SessionCommit> commits,
  required List<String> prs,
  int maxCommits = 8,
}) {
  final kept = [
    for (final commit in commits)
      if (!_private.hasMatch(commit.subject)) commit,
  ];
  final links = [
    for (final pr in prs)
      if (!_private.hasMatch(pr)) pr,
  ];
  if (kept.isEmpty && links.isEmpty) return null;
  final decisions = <String>[
    for (final commit in kept)
      for (final line in const LineSplitter().convert(commit.body))
        if (line.startsWith('Decision:') && !_private.hasMatch(line))
          line.trim(),
  ];
  final lines = <String>[
    'Logged at session end: the agent did not log this session.',
    '',
    for (final commit in kept.take(maxCommits))
      '- ${commit.subject} (`${commit.hash}`)',
    if (kept.length > maxCommits) '- and ${kept.length - maxCommits} more',
    for (final decision in decisions.toSet()) '- $decision',
    for (final pr in links) '- PR: $pr',
  ];
  final first = kept.isEmpty ? 'pull requests' : kept.first.subject;
  final title = kept.length > 1
      ? '$repo: $first, +${kept.length - 1}'
      : '$repo: $first';
  return (
    title: title.length > 90 ? '${title.substring(0, 87)}...' : title,
    summary: lines.join('\n'),
  );
}
