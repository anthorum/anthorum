// Surface: moreIncoming
import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        AgentFact,
        HealOutcome,
        HealRecord,
        Lesson,
        LessonKind,
        enrichIgnoreEntity,
        enrichLessons,
        factStatus,
        forgetLesson,
        heldFactIds,
        loadEnrichLessons,
        loadHealLedger,
        readFactDecisions,
        readFactRecords,
        recentHeals,
        recordFactDecision;
import 'package:material_ui/material_ui.dart';

import '../../workspace_controller.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/library_toolbar.dart';
import '../heal_cards.dart' show healDetectorLabel, healSentence;
import 'package:anthorum_ui/ds/snack.dart';

enum LearnedGroup {
  fixed('Recently auto-fixed'),
  repairs('Repairs'),
  synced('Two versions, one kept'),
  tagged('Tags added'),
  names('Names'),
  saidNo('Said no'),
  decisions('Decisions');

  const LearnedGroup(this.label);
  final String label;

  /// Done to pages, so it is undone. The others are remembered and forgotten.
  bool get done =>
      this == fixed || this == repairs || this == synced || this == tagged;
}

/// One row: what was done or learned, and how to take it back.
class LearnedRow {
  const LearnedRow(
    this.group,
    this.id, {
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.takeBack,
    this.restore,
    this.path,
    this.undone = 'Repair undone',
  });
  final LearnedGroup group;
  final String id, title, subtitle;
  final IconData icon;

  /// Forgets or undoes. An answer is the reason why it could not.
  final Future<String?> Function() takeBack;

  /// Brings it back after [takeBack]. Null for a repair: its undo is the end
  /// of it.
  final Future<void> Function()? restore;
  final String? path;

  /// Said after [takeBack] of something done to pages.
  final String undone;
}

/// More of what Anthorum did by itself: rows of [LearnedGroup.fixed], or of a
/// group added for them.
typedef DidByItself = Future<List<LearnedRow>> Function();

/// What Anthorum did by itself and what it remembers (SL.10): the recent
/// repairs, the names it links by itself, what the owner said no to and the
/// decisions agents use.
class Learned extends ChangeNotifier {
  Learned(this._workspace, {this.did = const []}) {
    _workspace.addListener(_loadWhenIndexed);
    unawaited(load());
  }

  final WorkspaceController _workspace;

  /// Whether what was done to pages can be undone here.
  bool get mayUndo => !_workspace.groupReadOnly;

  /// Asked with the repairs, for what other parts of the app did.
  final List<DidByItself> did;

  List<LearnedRow>? rows;
  Object? error;
  bool _disposed = false;
  int _revision = 0;
  int _actions = 0;

  @override
  void dispose() {
    _disposed = true;
    _workspace.removeListener(_loadWhenIndexed);
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _loadWhenIndexed() {
    if (rows == null && error == null && _workspace.index != null) {
      unawaited(load());
    }
  }

  void beginAction() {
    _actions++;
    _revision++;
  }

  void endAction() {
    _actions--;
    if (_actions == 0) unawaited(load());
  }

  void remove(LearnedRow row) {
    _revision++;
    rows!.remove(row);
    _changed();
  }

  void putBack(LearnedRow row, int at) {
    _revision++;
    rows!.insert(at.clamp(0, rows!.length), row);
    _changed();
  }

  Future<void> load() async {
    if (_actions != 0) return;
    final revision = ++_revision;
    final storage = _workspace.vault?.storage;
    final index = _workspace.index;
    if (storage == null || index == null) return;
    error = null;
    try {
      final lessons = enrichLessons(index, await loadEnrichLessons(storage));
      final decisions = await readFactDecisions(storage);
      final facts = [
        for (final fact in await readFactRecords(storage))
          if (factStatus(fact, decisions) == 'accepted') fact,
      ]..sort((a, b) => b.since.compareTo(a.since));
      final held = await heldFactIds(storage, facts);
      final repairs = recentHeals(
        await loadHealLedger(storage),
        DateTime.now(),
        accepted: true,
        // Undoing a page that was made on request would leave it empty.
      ).where((r) => r.detector != 'create-page' && r.edits.isNotEmpty);
      final loaded = [
        for (final record in repairs) _repair(record),
        for (final more in did) ...await more(),
        for (final lesson in lessons) _lesson(lesson),
        for (final fact in facts) _fact(fact, held.contains(fact.id)),
      ];
      if (revision != _revision) return;
      rows = loaded;
    } on Object catch (failure) {
      if (revision != _revision) return;
      error = failure;
    }
    _changed();
  }

  LearnedRow _lesson(Lesson lesson) {
    Future<void> write({required bool recall}) async {
      await forgetLesson(
        _workspace.vault!.storage,
        lesson,
        device: _workspace.deviceId ?? 'unknown',
        now: DateTime.now(),
        recall: recall,
      );
      _workspace.lessonsChanged();
    }

    final name = lesson.surfaces.map((s) => '“$s”').join(', ');
    final page = lesson.page?.title ?? '';
    final entity = lesson.entity;
    final day = learnedDay(lesson.at);
    final times = lesson.times == 1 ? 'once' : '${lesson.times} times';
    return LearnedRow(
      lesson.kind == LessonKind.name ? LearnedGroup.names : LearnedGroup.saidNo,
      '${lesson.kind.name}-$entity-${lesson.surfaces.first}',
      icon: lesson.kind == LessonKind.name ? AppIcons.link : Icons.link_off,
      title: switch (lesson.kind) {
        LessonKind.name => '$name is $page',
        LessonKind.declined when entity == enrichIgnoreEntity =>
          '$name is not a page',
        LessonKind.declined when entity.startsWith('tag:') =>
          'No tag “${entity.substring(4)}”',
        LessonKind.declined when entity.startsWith('proposed:') =>
          'No page for $name',
        LessonKind.declined when entity.startsWith('marker:') =>
          'Not under $page: $name',
        LessonKind.declined when lesson.page == null => 'Not a loan: $name',
        LessonKind.declined => '$name is not $page',
      },
      subtitle: switch (lesson.kind) {
        LessonKind.name when lesson.automatic => 'Linked by itself $times',
        LessonKind.name => 'Accepted $times',
        LessonKind.declined => 'You said no',
      }.withDay(day),
      path: lesson.page?.path,
      takeBack: () async {
        await write(recall: false);
        return null;
      },
      restore: () => write(recall: true),
    );
  }

  LearnedRow _fact(AgentFact fact, bool held) {
    Future<void> decide(String decision) =>
        recordFactDecision(_workspace.vault!.storage, fact, decision);
    return LearnedRow(
      LearnedGroup.decisions,
      fact.id,
      icon: Icons.fact_check_outlined,
      title: fact.statement,
      subtitle: held
          ? 'Held back from agents: the text it rests on changed'
          : fact.validOn(DateTime.now().toIso8601String().substring(0, 10))
          ? 'Agents use it'.withDay(learnedDay(fact.since))
          : 'Agents do not use it: its dates have passed',
      path: fact.path,
      takeBack: () async {
        await decide('retracted');
        return null;
      },
      restore: () => decide('accepted'),
    );
  }

  LearnedRow _repair(HealRecord record) {
    final title =
        _workspace.index?.notesByPath[record.subject]?.title ?? record.subject;
    final words = healSentence(record, title);
    final edit = record.edits.first;
    final by = record.status == 'applied' ? 'Fixed by itself' : 'You said yes';
    return LearnedRow(
      record.status == 'applied' ? LearnedGroup.fixed : LearnedGroup.repairs,
      record.id,
      icon: Icons.healing,
      title: '${words.what} ${words.where}',
      subtitle:
          '${healDetectorLabel(record.detector)} · ${by.withDay(learnedDay(record.at))}\n'
          '${_short(edit.before)} -> ${_short(edit.after)}',
      path: record.subject,
      takeBack: () async => switch (await _workspace.undoHealFix(record)) {
        HealOutcome.done => null,
        HealOutcome.failed => 'Could not save the page. Try again',
        _ => 'The page changed since, so this repair stays',
      },
    );
  }

  static String _short(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (line.isEmpty) return 'nothing';
    return line.characters.length > 24 ? '${line.characters.take(24)}…' : line;
  }
}

/// The day of a row, with its year when that is not this one.
String learnedDay(String at) {
  final day = DateTime.tryParse(at)?.toLocal();
  if (day == null) return '';
  return day.year == DateTime.now().year ? dayMonth(day) : dayMonthYear(day);
}

/// Undoes or forgets [row], and says so.
Future<void> _takeBack(
  BuildContext context,
  Learned learned,
  LearnedRow row,
) async {
  final messenger = ScaffoldMessenger.of(context);
  // About the row just pressed, so it does not wait behind an older message.
  void say(String message) {
    messenger.hideCurrentSnackBar();
    showSnackOn(messenger, message);
  }

  final at = learned.rows!.indexOf(row);
  learned.beginAction();
  learned.remove(row);
  try {
    final problem = await row.takeBack();
    if (problem != null) {
      learned.putBack(row, at);
      say(problem);
      return;
    }
  } on Object catch (error, stack) {
    learned.putBack(row, at);
    showError(messenger, 'save this', error, stack: stack);
    return;
  } finally {
    learned.endAction();
  }
  final restore = row.restore;
  if (restore == null) {
    say(row.undone);
    return;
  }
  if (!context.mounted) return;
  showUndoSnack(
    context,
    row.group.done
        ? row.undone
        : row.group == LearnedGroup.names
        ? 'Forgotten. Links in your pages stay'
        : 'Forgotten',
    () async {
      learned.beginAction();
      try {
        await restore();
        learned.putBack(row, at);
      } on Object catch (error, stack) {
        showError(messenger, 'save this', error, stack: stack);
      } finally {
        learned.endAction();
      }
    },
  );
}

/// A heading for each group of [rows] that has one, then its rows: one lazy
/// list, because a year of answers is long.
class LearnedRows extends StatelessWidget {
  const LearnedRows({
    super.key,
    required this.learned,
    required this.rows,
    this.onOpenPath,
  });

  final Learned learned;
  final List<LearnedRow> rows;
  final ValueChanged<String>? onOpenPath;

  @override
  Widget build(BuildContext context) {
    final items = <Object>[
      for (final group in LearnedGroup.values)
        if (rows.where((r) => r.group == group).toList() case final mine
            when mine.isNotEmpty) ...[
          (group, mine.length),
          ...mine,
        ],
    ];
    return SliverList.builder(
      itemCount: items.length,
      itemBuilder: (context, i) => switch (items[i]) {
        (final LearnedGroup group, final int count) => AppSectionHeader(
          title: group.label,
          count: count,
        ),
        final LearnedRow row => _tile(context, row),
        _ => const SizedBox.shrink(),
      },
    );
  }

  Widget _tile(BuildContext context, LearnedRow row) {
    final open = onOpenPath;
    final path = row.path;
    return AppTile(
      key: Key('learned-${row.id}'),
      flat: true,
      icon: row.icon,
      title: row.title,
      subtitle: row.subtitle,
      onTap: open == null || path == null ? null : () => open(path),
      trailing: row.group.done && !learned.mayUndo
          ? null
          : TextButton(
              onPressed: () => unawaited(_takeBack(context, learned, row)),
              child: Text(row.group.done ? 'Undo' : 'Forget'),
            ),
    );
  }
}

/// Said instead of the rows when they could not be read.
class LearnedError extends StatelessWidget {
  const LearnedError({super.key, required this.learned});

  final Learned learned;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: AppEmptyState.error(
      title: 'Could not read what was learned',
      hint: 'Check that the vault folder can be read, then try again.',
      details: '${learned.error}',
      primaryAction: FilledButton(
        onPressed: () => unawaited(learned.load()),
        child: const Text('Retry'),
      ),
    ),
  );
}

// Frame: incoming_remembers, incoming_forgotten
/// The part "Remembers" of Incoming: names, noes and decisions, each with
/// Forget, and a filter over them.
class RemembersPart extends StatefulWidget {
  const RemembersPart({super.key, required this.learned, this.onOpenPath});

  final Learned learned;
  final ValueChanged<String>? onOpenPath;

  @override
  State<RemembersPart> createState() => _RemembersPartState();
}

class _RemembersPartState extends State<RemembersPart> {
  final _search = TextEditingController();
  LearnedGroup? _only;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.learned,
    builder: (context, _) => _part(),
  );

  Widget _part() {
    final all = widget.learned.rows;
    if (widget.learned.error != null) {
      return LearnedError(learned: widget.learned);
    }
    final rows = [
      for (final row in all ?? const <LearnedRow>[])
        if (!row.group.done) row,
    ];
    if (rows.isEmpty) {
      return SliverToBoxAdapter(
        child: AppEmptyState(
          icon: Icons.school_outlined,
          title: all == null ? 'Reading…' : 'Nothing learned yet',
          hint: all == null
              ? ''
              : 'Accept or reject a suggestion in Incoming, and it shows here.',
          loading: all == null,
        ),
      );
    }
    final words = _search.text.trim().toLowerCase();
    final found = [
      for (final row in rows)
        if ((_only == null || _only == row.group) &&
            '${row.title} ${row.subtitle}'.toLowerCase().contains(words))
          row,
    ];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: LibraryToolbar(
            controller: _search,
            hintText: 'Filter what was learned',
            onChanged: (_) => setState(() {}),
            chips: [
              LibraryFilterChip(
                label: 'All',
                selected: _only == null,
                onSelected: (_) => setState(() => _only = null),
              ),
              for (final group in LearnedGroup.values)
                if (rows.any((r) => r.group == group))
                  LibraryFilterChip(
                    label: group.label,
                    selected: _only == group,
                    onSelected: (on) =>
                        setState(() => _only = on ? group : null),
                  ),
            ],
          ),
        ),
        if (found.isEmpty)
          const SliverToBoxAdapter(
            child: AppEmptyState(
              icon: Icons.school_outlined,
              title: 'No match',
              hint: 'Try another word, or choose All.',
            ),
          )
        else
          LearnedRows(
            learned: widget.learned,
            rows: found,
            onOpenPath: widget.onOpenPath,
          ),
      ],
    );
  }
}

extension on String {
  String withDay(String day) => day.isEmpty ? this : '$this · $day';
}
