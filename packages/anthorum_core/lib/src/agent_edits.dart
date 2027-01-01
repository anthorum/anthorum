// Changes an agent suggests to notes (SL.8). When the vault says that agents
// only propose, the write tools of the MCP server save one file per change
// here instead of touching a note. A person accepts it in Incoming or with
// `anthorum proposals`; only then is the note written.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'agent_facts.dart' show factKind;
import 'attention.dart';
import 'enrich.dart' show appendAboveAutoBlock, autoEntitiesMarker;
import 'settings_file.dart';
import 'storage.dart';
import 'write_turns.dart';

Future<void> _noteReplacements = Future.value();

/// Writes [after] to the note at [path], but only over [before] (null: the
/// note must not exist yet). Throws when the app, a sync or another call wrote
/// the note since it was read: that text stays.
Future<void> replaceNoteIfUnchanged(
  VaultStorage storage,
  String path,
  String? before,
  String after,
) {
  final done = _noteReplacements.then(
    (_) => storage.alone(() async {
      final now = await storage.exists(path)
          ? await storage.readText(path)
          : null;
      if (now != before) {
        throw FormatException(
          before == null
              ? 'The note was made meanwhile. Read it, then try again.'
              : 'The note changed meanwhile. Read it again, then try again.',
        );
      }
      await storage.writeText(path, after);
    }),
  );
  _noteReplacements = done.onError((_, _) {});
  return done;
}

/// One JSON file per proposal, written once and never changed.
const agentProposalsDir = '_system/proposals';

/// How agents may write in this vault: `{"writes": "propose"|"direct",
/// "direct": ["save_conversation", "owner:<name>"]}`.
const agentWritesPath = '_system/settings/agents.json';

/// `source` of the decision rows on proposals.
const agentEditSource = 'agent-edit';

/// Proposals that may wait at once; more are refused (flood guard).
const maxWaitingAgentProposals = 50;

/// The write rule of a vault.
class AgentWrites {
  const AgentWrites({
    this.propose = false,
    this.direct = defaultDirect,
    this.stated = false,
  });

  /// The work log is the agent's own page, so it is not a change to a note.
  static const defaultDirect = {'save_conversation'};

  final bool propose;

  /// Whether the vault's own file gave this rule, and not its absence.
  final bool stated;

  /// Tools, and record owners as `owner:<name>`, that still write directly
  /// while [propose] is on.
  final Set<String> direct;

  /// Whether a call of [tool] (for records, by [owner]) becomes a proposal.
  bool proposes(String tool, {String? owner}) =>
      propose &&
      !direct.contains(tool) &&
      (owner == null || !direct.contains('owner:$owner'));

  Map<String, Object> toJson() => {
    'writes': propose ? 'propose' : 'direct',
    'direct': direct.toList()..sort(),
  };
}

/// Reads the write rule. No file means the tools write directly, as before
/// SL.8. A file that can't be read means propose: a damaged setting must not
/// open the notes.
Future<AgentWrites> readAgentWrites(VaultStorage storage) async {
  try {
    final json = await readSettingsMap(storage, agentWritesPath, now: true);
    if (json == null) return const AgentWrites();
    final direct = json['direct'];
    return AgentWrites(
      stated: true,
      propose: json['writes'] != 'direct',
      direct: direct == null
          ? AgentWrites.defaultDirect
          : {for (final name in direct as List) name as String},
    );
  } catch (_) {
    return const AgentWrites(propose: true);
  }
}

/// Keeps what else the file holds. Throws [UnreadableSettings] and writes
/// nothing when the file is damaged.
Future<void> writeAgentWrites(VaultStorage storage, AgentWrites rule) async {
  final all = await readSettingsMap(storage, agentWritesPath) ?? {};
  await storage.createDirectory('_system/settings');
  await storage.writeText(
    agentWritesPath,
    '${const JsonEncoder.withIndent('  ').convert({...all, ...rule.toJson()})}\n',
  );
}

/// Where [text] stands in [source] as whole lines: `Meet at 5` is not in
/// `Meet at 50 Main Street`.
List<int> _wholeLines(String source, String text) {
  final found = <int>[];
  if (text.isEmpty) return found;
  for (
    var at = source.indexOf(text);
    at >= 0;
    at = source.indexOf(text, at + 1)
  ) {
    final end = at + text.length;
    if ((at == 0 || source[at - 1] == '\n') &&
        (end == source.length || source[end] == '\n')) {
      found.add(at);
    }
  }
  return found;
}

/// How often [source] holds [text] as whole lines, blank lines around it aside.
int _timesIn(String source, String text) => _wholeLines(
  source,
  text.replaceAll(RegExp(r'^[\r\n]+|[\r\n]+$'), ''),
).length;

String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

/// One change to one note.
class AgentEdit {
  const AgentEdit._({
    required this.path,
    required this.kind,
    required this.after,
    this.before = '',
    this.start = 0,
    this.base,
    this.had = 0,
    this.among = 1,
  });

  final String path;

  /// `create` (a new note), `append` (text at the end, above the generated
  /// block) or `replace` (whole lines).
  final String kind;

  /// The replaced lines, and what comes instead (or is added).
  final String before, after;

  /// Where [before] stood in the note.
  final int start;

  /// sha256 of the note the agent saw.
  final String? base;

  /// How often the note held [after] before this change. Finding it there more
  /// often later means that the change has already arrived.
  final int had;

  /// How often the note held [before]. Of lines that read alike, the one left
  /// after an edit need not be the one that was meant.
  final int among;

  /// [had] of a proposal from before it was counted: never enough to tell.
  static const _unknown = 1 << 30;

  /// The change that turns [before] (null: no such note) into [after].
  factory AgentEdit.between(String path, String? before, String after) {
    if (before == null) {
      return AgentEdit._(path: path, kind: 'create', after: after);
    }
    final auto = before.indexOf(autoEntitiesMarker);
    final head = (auto < 0 ? before : before.substring(0, auto)).replaceFirst(
      RegExp(r'[\r\n]+$'),
      '',
    );
    final tail = auto < 0 ? '\n' : '\n\n${before.substring(auto)}';
    if (after.length > head.length + 1 + tail.length &&
        after.startsWith('$head\n') &&
        after.endsWith(tail)) {
      final line = after.substring(head.length + 1, after.length - tail.length);
      if (appendAboveAutoBlock(before, line) == after) {
        return AgentEdit._(
          path: path,
          kind: 'append',
          after: line,
          base: _sha(before),
          had: _timesIn(before, line),
        );
      }
    }
    // Whole lines around what differs, so the person reads sentences and the
    // place can be found again after other edits.
    var start = 0;
    final shorter = min(before.length, after.length);
    while (start < shorter && before[start] == after[start]) {
      start++;
    }
    var same = 0;
    while (same < shorter - start &&
        before[before.length - 1 - same] == after[after.length - 1 - same]) {
      same++;
    }
    var end = before.length - same;
    void widen() {
      start = start == 0 ? 0 : before.lastIndexOf('\n', start - 1) + 1;
      final next = before.indexOf('\n', end);
      end = next < 0 ? before.length : next;
    }

    widen();
    // Nothing but blank lines can't be found again: take the line before.
    while (before.substring(start, end).trim().isEmpty && start > 0) {
      start--;
      widen();
    }
    return AgentEdit._(
      path: path,
      kind: 'replace',
      among: _wholeLines(before, before.substring(start, end)).length,
      before: before.substring(start, end),
      after: after.substring(start, after.length - (before.length - end)),
      start: start,
      base: _sha(before),
      had: _timesIn(
        before,
        after.substring(start, after.length - (before.length - end)),
      ),
    );
  }

  /// [current] (null: no such note) with this change made, or null when the
  /// note has changed at that place since: the person's text wins.
  String? applyTo(String? current) {
    if (kind == 'create') {
      return current == null || current == after ? after : null;
    }
    if (current == null) return null;
    // Already made, here or on another device.
    bool made() => _timesIn(current, after) > had;
    if (kind == 'append') {
      return made() ? current : appendAboveAutoBlock(current, after);
    }
    if (before.isEmpty) return null;
    if (_sha(current) == base) {
      return current.replaceRange(start, start + before.length, after);
    }
    // Lines added beside [before] leave it in place.
    if (_wholeLines(after, before).isNotEmpty && made()) return current;
    final found = _wholeLines(current, before);
    if (found.length == 1 && among < 2) {
      return current.replaceRange(
        found.single,
        found.single + before.length,
        after,
      );
    }
    // One of several alike was changed already.
    return found.length < among && made() ? current : null;
  }

  Map<String, Object> toJson() => {
    'path': path,
    'kind': kind,
    if (kind == 'replace') ...{'start': start, 'before': before},
    'after': after,
    'base': ?base,
    // `fresh` is what versions before `had` read.
    if (had > 0) ...{'fresh': false, 'had': had},
    if (among > 1) 'among': among,
  };

  /// Whether [other] asks for the same change. A tool gives each task a new
  /// random id and a clock the time of the call, so those don't count.
  bool _isSameAs(AgentEdit other) {
    String text(AgentEdit edit) => edit.after
        .replaceAll(RegExp('mcp-[0-9a-f]{32}'), '')
        .replaceAll(RegExp(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3,6}Z'), '');
    return path == other.path &&
        kind == other.kind &&
        before == other.before &&
        // On the same text another place is another line that reads alike.
        (base != other.base || start == other.start) &&
        text(this) == text(other);
  }

  static AgentEdit _fromJson(Map json) {
    final edit = AgentEdit._(
      path: json['path'] as String,
      kind: json['kind'] as String,
      before: json['before'] as String? ?? '',
      after: json['after'] as String,
      start: json['start'] as int? ?? 0,
      base: json['base'] as String?,
      among: json['among'] as int? ?? 1,
      had: json['had'] as int? ?? (json['fresh'] == false ? _unknown : 0),
    );
    if (!const {'create', 'append', 'replace'}.contains(edit.kind) ||
        !_isProposablePath(edit.path)) {
      throw const FormatException('Invalid proposal');
    }
    return edit;
  }
}

/// Notes only, and never a decision record: those have `remember`.
bool _isProposablePath(String path) {
  final parts = path.split('/');
  return path.endsWith('.typ') &&
      !path.contains('\\') &&
      parts.length > 1 &&
      parts.every((part) => part.isNotEmpty && part != '.' && part != '..') &&
      const {
        'daily',
        'notes',
        'projects',
        'articles',
        'screenshots',
        'ext',
      }.contains(parts.first) &&
      !path.toLowerCase().startsWith('notes/records/$factKind/');
}

/// What one tool call would change.
class AgentProposal {
  const AgentProposal({
    required this.id,
    required this.at,
    required this.tool,
    required this.client,
    required this.title,
    required this.edits,
    this.origin = 'agent',
  });

  final String id, at, tool;

  /// The agent's program, by its own word: a label, not an identity.
  final String client;

  /// Where it came from: device, paired, share, pack, feed or agent (SL.11).
  final String origin;

  /// Title of the note it is about.
  final String title;
  final List<AgentEdit> edits;

  /// The note it is about.
  String get path => edits.first.path;

  Map<String, Object> toJson() => {
    'schema': 1,
    'id': id,
    'at': at,
    'origin': origin,
    'client': client,
    'tool': tool,
    'title': title,
    'edits': [for (final edit in edits) edit.toJson()],
  };

  static AgentProposal? tryParse(String text) {
    try {
      final json = jsonDecode(text) as Map;
      final edits = [
        for (final edit in json['edits'] as List)
          AgentEdit._fromJson(edit as Map),
      ];
      if (json['schema'] != 1 || edits.isEmpty) return null;
      return AgentProposal(
        id: json['id'] as String,
        at: json['at'] as String,
        origin: json['origin'] as String,
        client: json['client'] as String,
        tool: json['tool'] as String,
        title: json['title'] as String,
        edits: edits,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Saves a proposal and returns it, or the one that already waits when an agent
/// asks for the same change again. Refuses one more than
/// [maxWaitingAgentProposals].
Future<AgentProposal> saveAgentProposal(
  VaultStorage storage, {
  required String tool,
  required String client,
  required String title,
  required List<AgentEdit> edits,
  DateTime? now,
}) async {
  for (final edit in edits) {
    if (!_isProposablePath(edit.path)) {
      throw FormatException('Not a note that can be changed: ${edit.path}');
    }
  }
  final waiting = await waitingAgentProposals(storage);
  for (final proposal in waiting) {
    if (proposal.tool == tool &&
        proposal.edits.length == edits.length &&
        [
          for (final (i, edit) in edits.indexed)
            edit._isSameAs(proposal.edits[i]),
        ].every((same) => same)) {
      return proposal;
    }
  }
  if (waiting.length >= maxWaitingAgentProposals) {
    throw FormatException(
      '${waiting.length} proposals are waiting for the user. Ask the user to '
      'look at them in Incoming before proposing more.',
    );
  }
  final at = (now ?? DateTime.now()).toUtc().toIso8601String();
  final random = Random.secure();
  final proposal = AgentProposal(
    id:
        '${at.substring(0, 19).replaceAll(RegExp('[-:]'), '')}-'
        '${List.generate(4, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}',
    at: at,
    tool: tool,
    client: client,
    title: title,
    edits: edits,
  );
  await storage.createDirectory(agentProposalsDir);
  await storage.writeText(
    '$agentProposalsDir/${proposal.id}.json',
    '${jsonEncode(proposal.toJson())}\n',
  );
  return proposal;
}

/// Proposals without a decision, oldest first. [decisions] saves reading the
/// logs again.
Future<List<AgentProposal>> waitingAgentProposals(
  VaultStorage storage, {
  Iterable<Decision>? decisions,
}) async {
  if (!await storage.exists(agentProposalsDir)) return [];
  final decided = {
    for (final row
        in decisions ?? await loadDecisions(storage, includeEnrichment: false))
      if (row.source == agentEditSource) row.item,
  };
  final result = <AgentProposal>[];
  for (final file in await storage.list(path: agentProposalsDir)) {
    final name = file.path.split('/').last;
    if (file.isDirectory || !name.endsWith('.json')) continue;
    final id = name.substring(0, name.length - 5);
    if (decided.contains(id)) continue;
    final proposal = AgentProposal.tryParse(await storage.readText(file.path));
    // A file under another proposal's name could hide behind its decision.
    if (proposal != null && proposal.id == id) result.add(proposal);
  }
  return result..sort((a, b) => a.id.compareTo(b.id));
}

/// The notes as they would be with [proposal] accepted, by path, or null when
/// one of them changed at that place since.
Future<Map<String, String>?> planAgentProposal(
  VaultStorage storage,
  AgentProposal proposal,
) async {
  final result = <String, String>{};
  for (final edit in proposal.edits) {
    final path = edit.path;
    final current =
        result[path] ??
        (await storage.exists(path) ? await storage.readText(path) : null);
    final next = edit.applyTo(current);
    if (next == null) return null;
    guardNoteWrite(path, utf8.encode(next));
    result[path] = next;
  }
  return result;
}

/// Writes [proposal] into its notes and records the person's yes. False, and
/// no yes, when a note changed at that place since. [write] replaces the plain
/// file write for the app, whose open note can be ahead of the file: it gets
/// the text to save and the edit to make on newer text (null: does not fit),
/// and says whether the note was written.
Future<bool> acceptAgentProposal(
  VaultStorage storage,
  AgentProposal proposal, {
  required String device,
  Future<bool> Function(
    String path,
    String text,
    String? Function(String current) edit,
  )?
  write,
  void Function()? onWritten,
}) async {
  final plan = await planAgentProposal(storage, proposal);
  if (plan == null) return false;
  Future<bool> save(
    String path,
    String text,
    String? Function(String current) edit, {
    bool isNew = false,
  }) async {
    if (write != null) return write(path, text, edit);
    await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
    return inWriteTurn(storage, path, () async {
      final now = await storage.exists(path)
          ? await storage.readText(path)
          : null;
      // The note as it is by now, not as it was when the plan was made.
      final next = now == null
          ? (isNew ? text : null)
          : (isNew ? null : edit(now));
      if (next == null) return false;
      if (next != now) await storage.writeText(path, next);
      return true;
    });
  }

  // The notes written so far, with their text before: null for a new note.
  final before = <String, String?>{};
  Future<void> takeBack() async {
    for (final MapEntry(key: path, value: old) in before.entries) {
      final text = plan[path]!;
      try {
        if (old == null) {
          await inWriteTurn(storage, path, () async {
            if (await storage.readText(path) == text) {
              await storage.delete(path);
            }
          });
        } else {
          await save(path, old, (current) => current == text ? old : null);
        }
      } on Object {
        continue; // The others still go back; the proposal stays open.
      }
    }
  }

  for (final MapEntry(key: path, value: text) in plan.entries) {
    final String? old;
    final bool written;
    try {
      old = await storage.exists(path) ? await storage.readText(path) : null;
      if (old == text) continue;
      written = await save(path, text, (current) {
        String? next = current;
        for (final edit in proposal.edits) {
          if (edit.path != path || next == null) continue;
          next = edit.applyTo(next);
        }
        return next;
      }, isNew: old == null);
    } on Object {
      await takeBack();
      rethrow;
    }
    if (!written) {
      await takeBack();
      return false;
    }
    before[path] = old;
  }
  onWritten?.call();
  await decideAgentProposal(storage, proposal, 'accepted', device: device);
  return true;
}

/// Records what the person decided on [proposal]: `accepted` or `rejected`.
Future<void> decideAgentProposal(
  VaultStorage storage,
  AgentProposal proposal,
  String action, {
  required String device,
}) => appendDecisions(storage, device, [
  Decision(
    at: DateTime.now().toUtc().toIso8601String(),
    device: device,
    item: proposal.id,
    source: agentEditSource,
    action: action,
    target: proposal.path,
    context: '${proposal.tool} · ${proposal.client}',
    origin: proposal.origin,
  ),
]);
