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
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/library_toolbar.dart';
import '../heal_cards.dart' show healSentence;
import 'package:anthorum_ui/ds/snack.dart';

enum _Group {
  names('Names'),
  saidNo('Said no'),
  decisions('Decisions'),
  repairs('Repairs');

  const _Group(this.label);
  final String label;
}

/// One row: what was learned, and how to take it back.
class _Row {
  const _Row(
    this.group,
    this.id, {
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.takeBack,
    this.restore,
    this.path,
  });
  final _Group group;
  final String id, title, subtitle;
  final IconData icon;

  /// Forgets or undoes. An answer is the reason why it could not.
  final Future<String?> Function() takeBack;

  /// Null for a repair: its undo is the end of it.
  final Future<void> Function()? restore;
  final String? path;
}

// Surface: settingsMaintenance
// Frame: settings_learned, settings_learned_forgotten
/// Settings > Maintenance > What Anthorum learned (SL.10): the names it links
/// by itself, what the owner said no to, the decisions agents use and the
/// recent repairs, each with Forget or Undo.
class LearnedPage extends StatefulWidget {
  const LearnedPage({super.key, required this.workspace, this.onOpenPath});
  final WorkspaceController workspace;
  final ValueChanged<String>? onOpenPath;

  @override
  State<LearnedPage> createState() => _LearnedPageState();
}

class _LearnedPageState extends State<LearnedPage> {
  final _search = TextEditingController();
  List<_Row>? _rows;
  Object? _error;
  _Group? _only;

  WorkspaceController get _workspace => widget.workspace;

  @override
  void initState() {
    super.initState();
    _workspace.addListener(_loadWhenIndexed);
    unawaited(_load());
  }

  @override
  void dispose() {
    _workspace.removeListener(_loadWhenIndexed);
    _search.dispose();
    super.dispose();
  }

  void _loadWhenIndexed() {
    if (_rows == null && _error == null && _workspace.index != null) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final storage = _workspace.vault?.storage;
    final index = _workspace.index;
    if (storage == null || index == null) return;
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
      final rows = [
        for (final lesson in lessons) _lesson(lesson),
        for (final fact in facts) _fact(fact, held.contains(fact.id)),
        for (final record in repairs) _repair(record),
      ];
      if (mounted) {
        setState(() {
          _rows = rows;
          _error = null;
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  _Row _lesson(Lesson lesson) {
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
    final day = _day(lesson.at);
    final times = lesson.times == 1 ? 'once' : '${lesson.times} times';
    return _Row(
      lesson.kind == LessonKind.name ? _Group.names : _Group.saidNo,
      '${lesson.kind.name}-$entity-${lesson.surfaces.first}',
      icon: lesson.kind == LessonKind.name ? AppIcons.link : Icons.link_off,
      title: switch (lesson.kind) {
        LessonKind.name => '$name is $page',
        LessonKind.takenOut => '$name may not be $page',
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
        LessonKind.takenOut => 'You took the link out, so it asks first',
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

  _Row _fact(AgentFact fact, bool held) {
    Future<void> decide(String decision) =>
        recordFactDecision(_workspace.vault!.storage, fact, decision);
    return _Row(
      _Group.decisions,
      fact.id,
      icon: Icons.fact_check_outlined,
      title: fact.statement,
      subtitle: held
          ? 'Held back from agents: the text it rests on changed'
          : fact.validOn(DateTime.now().toIso8601String().substring(0, 10))
          ? 'Agents use it'.withDay(_day(fact.since))
          : 'Agents do not use it: its dates have passed',
      path: fact.path,
      takeBack: () async {
        await decide('retracted');
        return null;
      },
      restore: () => decide('accepted'),
    );
  }

  _Row _repair(HealRecord record) {
    final title =
        _workspace.index?.notesByPath[record.subject]?.title ?? record.subject;
    final words = healSentence(record, title);
    final edit = record.edits.first;
    final by = record.status == 'applied' ? 'Fixed by itself' : 'You said yes';
    return _Row(
      _Group.repairs,
      record.id,
      icon: Icons.healing,
      title: '${words.what} ${words.where}',
      subtitle:
          '${by.withDay(_day(record.at))}\n'
          '${_short(edit.before)} -> ${_short(edit.after)}',
      path: record.subject,
      takeBack: () async => switch (await _workspace.undoHealFix(record)) {
        HealOutcome.done => null,
        HealOutcome.failed => 'Could not save the page. Try again',
        _ => 'The page changed since, so this repair stays',
      },
    );
  }

  static String _day(String at) {
    final day = DateTime.tryParse(at)?.toLocal();
    if (day == null) return '';
    return day.year == DateTime.now().year ? dayMonth(day) : dayMonthYear(day);
  }

  static String _short(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (line.isEmpty) return 'nothing';
    return line.characters.length > 24 ? '${line.characters.take(24)}…' : line;
  }

  /// About the row just pressed, so it does not wait behind an older message.
  void _say(String message) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    showSnack(context, message);
  }

  Future<void> _takeBack(_Row row) async {
    final at = _rows!.indexOf(row);
    setState(() => _rows!.remove(row));
    void putBack() {
      if (!mounted) return;
      setState(() => _rows!.insert(at.clamp(0, _rows!.length), row));
    }

    try {
      final problem = await row.takeBack();
      if (problem != null) {
        putBack();
        if (mounted) _say(problem);
        return;
      }
    } on Object catch (error, stack) {
      putBack();
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'save this',
          error,
          stack: stack,
        );
      }
      return;
    }
    if (!mounted) return;
    final restore = row.restore;
    if (restore == null) {
      _say('Repair undone');
      return;
    }
    showUndoSnack(
      context,
      row.group == _Group.names
          ? 'Forgotten. Links in your pages stay'
          : 'Forgotten',
      () async {
        try {
          await restore();
          putBack();
        } on Object catch (error, stack) {
          if (mounted) {
            showError(
              ScaffoldMessenger.of(context),
              'save this',
              error,
              stack: stack,
            );
          }
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('What Anthorum learned')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kListMaxWidth),
        child: _body(),
      ),
    ),
  );

  Widget _body() {
    final rows = _rows;
    if (_error != null) {
      return AppEmptyState.error(
        title: 'Could not read what was learned',
        hint: 'Check that the vault folder can be read, then try again.',
        details: '$_error',
        primaryAction: FilledButton(
          onPressed: () {
            setState(() => _error = null);
            unawaited(_load());
          },
          child: const Text('Retry'),
        ),
      );
    }
    if (rows == null || rows.isEmpty) {
      return AppEmptyState(
        icon: Icons.school_outlined,
        title: rows == null ? 'Reading…' : 'Nothing learned yet',
        hint: rows == null
            ? ''
            : 'Accept or reject a suggestion in Incoming, and it shows here.',
        loading: rows == null,
      );
    }
    final words = _search.text.trim().toLowerCase();
    final found = [
      for (final row in rows)
        if ('${row.title} ${row.subtitle}'.toLowerCase().contains(words)) row,
    ];
    // Headings and rows in one lazy list: a year of answers is long.
    final items = <Object>[
      for (final group in _Group.values)
        if (_only == null || _only == group)
          if (found.where((r) => r.group == group).toList() case final mine
              when mine.isNotEmpty) ...[
            (group, mine.length),
            ...mine,
          ],
    ];
    return Column(
      children: [
        LibraryToolbar(
          controller: _search,
          hintText: 'Filter what was learned',
          onChanged: (_) => setState(() {}),
          chips: [
            LibraryFilterChip(
              label: 'All',
              selected: _only == null,
              onSelected: (_) => setState(() => _only = null),
            ),
            for (final group in _Group.values)
              if (rows.any((r) => r.group == group))
                LibraryFilterChip(
                  label: group.label,
                  selected: _only == group,
                  onSelected: (on) => setState(() => _only = on ? group : null),
                ),
          ],
        ),
        Expanded(
          child: items.isEmpty
              ? const AppEmptyState(
                  icon: Icons.school_outlined,
                  title: 'No match',
                  hint: 'Try another word, or choose All.',
                )
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, i) => switch (items[i]) {
                    (final _Group group, final int count) => AppSectionHeader(
                      title: group.label,
                      count: count,
                    ),
                    final _Row row => _tile(row),
                    _ => const SizedBox.shrink(),
                  },
                ),
        ),
      ],
    );
  }

  Widget _tile(_Row row) {
    final open = widget.onOpenPath;
    final path = row.path;
    return AppTile(
      key: Key('learned-${row.id}'),
      flat: true,
      icon: row.icon,
      title: row.title,
      subtitle: row.subtitle,
      onTap: open == null || path == null ? null : () => open(path),
      trailing: TextButton(
        onPressed: () => unawaited(_takeBack(row)),
        child: Text(row.group == _Group.repairs ? 'Undo' : 'Forget'),
      ),
    );
  }
}

extension on String {
  String withDay(String day) => day.isEmpty ? this : '$this · $day';
}
