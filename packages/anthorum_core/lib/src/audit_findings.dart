// What became of the findings of an audit (FAST.56): the ledger of findings
// against the result files of the tasks that closed them. Texts in, text out.

import 'dart:convert';

/// How a finding stands.
enum FindingState {
  closed('fixed or gone'),
  noFault('not a fault'),
  device('needs a device'),
  moved('moved to another task'),
  open('open'),
  missing('no result yet');

  const FindingState(this.label);
  final String label;
}

/// One finding: its [id], the task that takes it and where it is.
typedef Finding = ({String id, String task, String path, String what});

/// Rows of a ledger: a head line that names the columns `id`, `path` and
/// `task` (or `lane`), and `what` when there is one.
List<Finding> decodeFindings(String tsv) {
  final lines = const LineSplitter().convert(tsv);
  final head = lines.isEmpty ? const <String>[] : lines.first.split('\t');
  final id = head.indexOf('id'), path = head.indexOf('path');
  final task = head.contains('task')
      ? head.indexOf('task')
      : head.indexOf('lane');
  final what = head.indexOf('what');
  if (id < 0 || path < 0 || task < 0) {
    throw const FormatException(
      'The first line of the findings needs the columns id, path and task',
    );
  }
  return [
    for (final line in lines.skip(1))
      if (line.split('\t') case final cells when cells.length > task)
        (
          id: cells[id],
          task: cells[task],
          path: cells[path],
          what: what >= 0 && what < cells.length ? cells[what] : '',
        ),
  ];
}

/// `id` to what was written about it, of one result file.
Map<String, String> decodeResults(String tsv) => {
  for (final line in const LineSplitter().convert(tsv))
    if (line.split('\t') case [
      final id,
      final said,
      ...,
    ] when id != 'id' && said.trim().isNotEmpty)
      id: said.trim(),
};

/// What a result says. Anything that is not clearly closed stays open.
FindingState findingState(String said) {
  final s = said.toLowerCase();
  if (s.contains('needs a device')) return FindingState.device;
  if (s.startsWith('moved')) return FindingState.moved;
  if (s.startsWith('not a fault')) return FindingState.noFault;
  if (RegExp(r'^(?:fixed|gone|pr \d)').hasMatch(s)) return FindingState.closed;
  return FindingState.open;
}

/// The findings of [ledger] by task and state, and each one that is not
/// closed. [results]: result file name to [decodeResults]; when two speak of
/// one finding, the one that closes it counts.
String findingsText(
  List<Finding> ledger,
  Map<String, Map<String, String>> results, {
  int? most = 40,
}) {
  final state = <String, (FindingState, String)>{};
  for (final MapEntry(key: file, value: said) in results.entries) {
    said.forEach((id, text) {
      final now = findingState(text);
      final before = state[id];
      if (before == null || now.index < before.$1.index) {
        state[id] = (now, '$text ($file)');
      }
    });
  }
  FindingState of(Finding f) => state[f.id]?.$1 ?? FindingState.missing;
  String counts(Iterable<Finding> rows) => [
    for (final s in FindingState.values)
      if (rows.where((f) => of(f) == s).length case final n when n > 0)
        '${s.label} $n',
  ].join(', ');

  final tasks = <String, List<Finding>>{};
  for (final f in ledger) {
    (tasks[f.task] ??= []).add(f);
  }
  final left = [
    for (final f in ledger)
      if (!const {FindingState.closed, FindingState.noFault}.contains(of(f))) f,
  ];
  final known = {for (final f in ledger) f.id};
  final strange = state.keys.where((id) => !known.contains(id)).toList()
    ..sort();
  final shown = most == null ? left : left.take(most).toList();
  return [
    '${ledger.length} findings: ${counts(ledger)}',
    for (final t in tasks.keys.toList()..sort())
      '  $t: ${tasks[t]!.length}; ${counts(tasks[t]!)}',
    if (left.isNotEmpty) 'Not closed: ${left.length}',
    for (final f in shown)
      '  ${f.id} ${f.task} ${f.path}: ${state[f.id]?.$2 ?? of(f).label}',
    if (shown.length < left.length)
      '  ... ${left.length - shown.length} more (--all lists them)',
    if (strange.isNotEmpty) 'Results for no finding: ${strange.join(', ')}',
  ].join('\n');
}
