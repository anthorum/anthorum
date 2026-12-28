import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'failed_article_row.dart';
import 'package:anthorum_core/models.dart';
import '../processing_jobs.dart';
import '../rich_editor.dart';
import '../vault.dart';
import 'package:anthorum_ui/date_format.dart';
import 'task_row.dart';
import 'task_fields.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// The heading above today's page: "Today · Tue 22 Dec", with [actions] at
/// the end of the row. Another day (the app was left open over midnight with
/// unsaved text, or a swipe is on its way) shows its date alone.
class JournalHeading extends StatelessWidget {
  const JournalHeading({
    super.key,
    required this.day,
    this.dirty = false,
    this.actions = const [],
  });

  final DateTime day;
  final bool dirty;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final date = compactHumanDate(day);
    final label = isoDay(day) == isoDay(DateTime.now())
        ? 'Today · $date'
        : date;
    return Padding(
      padding: const EdgeInsets.only(left: kEditorInset),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinTapTarget),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  '$label${dirty ? ' •' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// The days before today, newest first, as a sliver under today's page. Each
/// is a row with its date and one line of its text: the arrow opens the day in
/// place, the title opens it as a page. Rows, and the files behind them, load
/// as they scroll into view.
class JournalFeed extends StatefulWidget {
  const JournalFeed({
    super.key,
    this.events = const [],
    required this.vault,
    required this.index,
    this.indexRevision = 0,
    required this.onOpenPath,
    this.before,
    this.resolveKind,
    this.onAtomTap,
    this.onSetStatus,
    this.onSetField,
    this.processingJobs,
    this.onHelp,
  });

  /// Opens Help from a journal without earlier days (a new vault).
  final VoidCallback? onHelp;

  final Future<void> Function(TaskRef, String)? onSetStatus;
  final Future<void> Function(TaskRef, String, String)? onSetField;
  final List<CalendarItem> events;
  final Vault? vault;
  final VaultIndex? index;

  /// Changes with the contents of [index]: a scan fills the same object again,
  /// so its identity says nothing.
  final int indexRevision;
  final ValueChanged<String> onOpenPath;
  final ValueChanged<String>? onAtomTap;
  final ProcessingJobs? processingJobs;

  /// Only days before this one; null lists every day.
  final DateTime? before;

  /// Note kind behind a `#tylog.ref-note` target, for the chip icon. Supplied by
  /// the shell so it can use the retained [LinkResolver] — this used to be
  /// computed here, which meant building a whole-vault resolver per chip.
  final String? Function(String target)? resolveKind;

  @override
  State<JournalFeed> createState() => _JournalFeedState();
}

class _JournalFeedState extends State<JournalFeed> {
  Future<Uint8List?> _readAsset(String path) async {
    final v = widget.vault;
    if (v == null) return null;
    try {
      return await v.storage.readBytes(path.replaceFirst(RegExp(r'^/+'), ''));
    } catch (_) {
      return null;
    }
  }

  (VaultIndex?, int)? _daysFor;
  List<NoteRef>? _cachedDays;
  final _tasksByNote = <String, Map<String, TaskRef>>{};

  /// Sources read lately, oldest use first. A row keeps the one it shows.
  static const _sourceCacheLimit = 64;
  final _sources = <String, Future<String>>{};

  /// Days opened in place, kept with the scroll position, so coming back from
  /// a page finds the Journal as it was left.
  Set<String> _open = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final saved = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: 'journal-open-days');
    if (saved is Set<String>) _open = saved;
  }

  void _toggle(String path) {
    final open = {..._open};
    if (!open.remove(path)) open.add(path);
    setState(() => _open = open);
    PageStorage.maybeOf(
      context,
    )?.writeState(context, _open, identifier: 'journal-open-days');
  }

  @override
  void didUpdateWidget(JournalFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.vault != oldWidget.vault) {
      _sources.clear();
      _open = {};
    }
  }

  /// Newest day first.
  ///
  /// Keyed on the day, never the path: a daily whose header omitted `date:`
  /// used to fall back to `daily/2026/08/...`, and `d` sorts above `2` — so a
  /// handful of undated notes pushed *today* six entries down the feed. The
  /// scanner now derives the day from the path, and this fallback keeps a
  /// stray null from ever outranking a real day.
  List<NoteRef> _days() {
    final key = (widget.index, widget.indexRevision);
    if (_daysFor == key && _cachedDays != null) {
      return _cachedDays!;
    }
    final previous = {
      for (final day in _cachedDays ?? const <NoteRef>[]) day.path: day,
    };
    _daysFor = key;
    _tasksByNote.clear();
    for (final task in widget.index?.tasks ?? const <TaskRef>[]) {
      (_tasksByNote[task.notePath] ??= {}).putIfAbsent(task.id, () => task);
    }
    final days = (widget.index?.notes ?? const <NoteRef>[])
        .where((note) => note.kind == 'daily')
        .toList();
    final currentByPath = {for (final day in days) day.path: day};
    for (final entry in previous.entries) {
      final replacement = currentByPath[entry.key];
      if (replacement == null || _sourceChanged(entry.value, replacement)) {
        _sources.remove(entry.key);
      }
    }
    return _cachedDays = days..sort((a, b) => _dayKey(b).compareTo(_dayKey(a)));
  }

  bool _sourceChanged(NoteRef previous, NoteRef current) =>
      previous.contentHash != current.contentHash ||
      previous.fingerprint != current.fingerprint ||
      (previous.contentHash == null &&
          previous.fingerprint == null &&
          !identical(previous, current));

  Future<String> _sourceFor(NoteRef day) {
    final source =
        _sources.remove(day.path) ?? widget.vault!.storage.readText(day.path);
    _sources[day.path] = source;
    if (_sources.length > _sourceCacheLimit) {
      _sources.remove(_sources.keys.first);
    }
    return source;
  }

  List<CalendarItem> _eventsOn(String day) =>
      widget.events.where((e) => e.date == day).toList()
        ..sort((a, b) => (a.start ?? '').compareTo(b.start ?? ''));

  Widget _eventRow(CalendarItem event) => ListTile(
    dense: true,
    leading: const Icon(AppIcons.calendarEvent),
    title: Text(event.title),
    subtitle: event.start == null
        ? null
        : Text(
            event.start!.contains('T')
                ? event.start!
                      .split('T')
                      .last
                      .substring(0, min(5, event.start!.split('T').last.length))
                : event.start!,
          ),
    onTap: () => widget.onOpenPath(event.notePath),
    trailing: event.notePath.startsWith('events/')
        ? IconButton(
            tooltip: 'Write about this',
            icon: const Icon(AppIcons.edit),
            onPressed: () => widget.onOpenPath(event.notePath),
          )
        : null,
  );

  static final _dayInPath = RegExp(r'(\d{4}-\d{2}-\d{2})\.typ$');

  static String _dayKey(NoteRef note) =>
      note.date ?? _dayInPath.firstMatch(note.path)?.group(1) ?? '';

  @override
  Widget build(BuildContext context) {
    final before = widget.before == null ? null : isoDay(widget.before!);
    final all = _days();
    // Sorted newest first, so the days to hide are at the front.
    final skip = before == null
        ? 0
        : all.takeWhile((day) => _dayKey(day).compareTo(before) >= 0).length;
    final count = all.length - skip;
    if (count == 0) {
      return SliverToBoxAdapter(
        child: widget.index == null
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: kEditorInset,
                  vertical: kSpace12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Earlier days show up here.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (widget.onHelp case final help?)
                      TextButton(
                        key: const ValueKey('journal-help'),
                        onPressed: help,
                        child: const Text('New here? See how it works'),
                      ),
                  ],
                ),
              ),
      );
    }
    return SliverList.builder(
      itemCount: count,
      itemBuilder: (context, i) {
        final day = all[skip + i];
        return _JournalDay(
          key: ValueKey(day.path),
          dayKey: _dayKey(day),
          title: DateTime.tryParse(_dayKey(day)) == null
              ? day.title
              : compactHumanDate(DateTime.parse(_dayKey(day))),
          open: _open.contains(day.path),
          read: () => _sourceFor(day),
          forget: () => _sources.remove(day.path),
          onToggle: () => _toggle(day.path),
          onOpenPage: () => widget.onOpenPath(day.path),
          body: (source) => _body(day, source),
        );
      },
    );
  }

  /// A day opened in place: its agenda, its text and its failed links.
  List<Widget> _body(NoteRef day, String source) => [
    // Collapsed: a term of recurring classes used to bury the day's own text
    // under a screen of rows.
    if (_eventsOn(_dayKey(day)) case final events when events.isNotEmpty)
      ExpansionTile(
        // Own storage slot: unkeyed, it read a sibling scroll offset (double)
        // as its bool and every day turned grey.
        key: PageStorageKey('journal-agenda-${_dayKey(day)}'),
        dense: true,
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        title: Text('Schedule · ${events.length}'),
        children: [for (final e in events) _eventRow(e)],
      ),
    if (AnthorumDocument.parse(source).visibleText.trim().isEmpty)
      TextButton.icon(
        onPressed: () => widget.onOpenPath(day.path),
        icon: const Icon(AppIcons.edit),
        label: const Text('Start writing…'),
      )
    else
      AnthorumReadView(
        source: source,
        foldScope: day.path,
        taskBuilder: (source) {
          final parsed = taskFromSource(source, notePath: day.path);
          final task = _tasksByNote[day.path]?[parsed.id] ?? parsed;
          return TaskRow(
            task: task,
            onOpenPath: widget.onOpenPath,
            onSetStatus: widget.onSetStatus,
            onSetField: widget.onSetField,
            compact: true,
          );
        },
        imageResolver: _readAsset,
        resolveKind: widget.resolveKind,
        onAtomTap: (source) {
          if (source.trimLeft().startsWith('#table(')) {
            widget.onOpenPath(day.path);
          } else {
            widget.onAtomTap?.call(source);
          }
        },
      ),
    if (widget.processingJobs case final jobs?)
      ListenableBuilder(
        listenable: jobs,
        builder: (context, _) => AnimatedSize(
          duration: kMotionDock,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final job in jobs.jobs.where(
                (job) =>
                    job.kind == 'articles' &&
                    job.failed &&
                    job.text('origin') == day.path,
              ))
                FailedArticleRow(jobs: jobs, job: job),
            ],
          ),
        ),
      ),
  ];
}

/// The first line of a day's text, for its closed row.
String journalLine(String source) {
  final document = AnthorumDocument.parse(source);
  return document
      .plainText(TextRange(start: 0, end: document.visibleText.length))
      .split('\n')
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
}

class _JournalDay extends StatefulWidget {
  const _JournalDay({
    super.key,
    required this.dayKey,
    required this.title,
    required this.open,
    required this.read,
    required this.forget,
    required this.onToggle,
    required this.onOpenPage,
    required this.body,
  });

  final String dayKey;
  final String title;
  final bool open;
  final Future<String> Function() read;
  final VoidCallback forget;
  final VoidCallback onToggle;
  final VoidCallback onOpenPage;
  final List<Widget> Function(String source) body;

  @override
  State<_JournalDay> createState() => _JournalDayState();
}

class _JournalDayState extends State<_JournalDay> {
  Future<({String source, String line})>? _day;
  Future<String>? _source;
  bool _waiting = false;

  /// Reads the day, unless the list is flying past: then a fling through
  /// years of days would queue one file read for each.
  void _load() {
    if (_day == null &&
        Scrollable.recommendDeferredLoadingForContext(context)) {
      if (_waiting) return;
      _waiting = true;
      SchedulerBinding.instance.scheduleFrameCallback((_) {
        _waiting = false;
        if (mounted) setState(() {});
      });
      return;
    }
    final source = widget.read();
    if (identical(source, _source)) return;
    _source = source;
    _day = source.then((text) => (source: text, line: journalLine(text)));
  }

  @override
  Widget build(BuildContext context) {
    _load();
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('journal-day-${widget.dayKey}'),
            onTap: widget.onOpenPage,
            child: Padding(
              padding: const EdgeInsets.only(left: kEditorInset),
              child: FutureBuilder(
                future: _day,
                builder: (context, snapshot) {
                  final day = snapshot.data;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: kSpace8,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.title,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  if (!widget.open)
                                    // Always one line high, so a row keeps
                                    // its size when its text arrives.
                                    Text(
                                      snapshot.hasError
                                          ? 'Could not read this day.'
                                          : day == null
                                          ? ''
                                          : day.line.isEmpty
                                          ? 'Nothing written'
                                          : day.line,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            key: ValueKey('journal-arrow-${widget.dayKey}'),
                            tooltip: widget.open
                                ? 'Close ${widget.title}'
                                : 'Show ${widget.title} here',
                            icon: Icon(
                              widget.open
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                            ),
                            onPressed: widget.onToggle,
                          ),
                        ],
                      ),
                      if (widget.open)
                        Padding(
                          padding: const EdgeInsets.only(
                            right: kEditorInset,
                            bottom: kSpace12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: snapshot.hasError
                                ? [
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(Icons.error_outline),
                                      title: const Text(
                                        'Could not read this day.',
                                      ),
                                      trailing: TextButton(
                                        onPressed: () {
                                          widget.forget();
                                          setState(() {});
                                        },
                                        child: const Text('Retry'),
                                      ),
                                    ),
                                  ]
                                : day == null
                                ? const [LinearProgressIndicator()]
                                : widget.body(day.source),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}
