import 'dart:math' show min;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'failed_article_row.dart';
import '../models.dart';
import '../processing_jobs.dart';
import '../rich_editor.dart';
import '../vault.dart';
import 'date_format.dart';
import 'loading.dart';
import 'task_row.dart';
import 'task_fields.dart';
import 'constants.dart';
import 'ds/app_empty_state.dart';

class JournalFeed extends StatefulWidget {
  const JournalFeed({
    super.key,
    this.events = const [],
    required this.vault,
    required this.index,
    required this.onOpenPath,
    this.resolveKind,
    this.onAtomTap,
    this.onSetStatus,
    this.onSetField,
    this.processingJobs,
  });

  final Future<void> Function(TaskRef, String)? onSetStatus;
  final Future<void> Function(TaskRef, String, String)? onSetField;
  final List<CalendarItem> events;
  final Vault? vault;
  final VaultIndex? index;
  final ValueChanged<String> onOpenPath;
  final ValueChanged<String>? onAtomTap;
  final ProcessingJobs? processingJobs;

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

  VaultIndex? _daysIndex;
  List<NoteRef>? _cachedDays;
  final _tasksByNote = <String, Map<String, TaskRef>>{};
  static const _sourceCacheLimit = 32;
  final _sources = <String, Future<String>>{};
  final _loadedPaths = <String>{};
  Set<String> _activeSourcePaths = {};
  Set<String> _buildingSourcePaths = {};
  bool _sourceTrimScheduled = false;
  final _scroll = ScrollController();
  int _visibleDays = 1;
  bool _growing = false;
  bool _bootstrapping = false;
  double _extentAtGrow = -1;

  // Growing past a day whose content hasn't loaded yet cascades: pending
  // rows render as tiny placeholders, so "near the bottom" stays true and
  // one fling would inflate the window to every day at once. Gate all
  // growth on the newest visible day having finished loading.
  bool _lastVisibleLoaded(List<NoteRef> days) {
    if (_visibleDays > days.length) return true;
    return days[_visibleDays - 1].path.isEmpty ||
        _loadedPaths.contains(days[_visibleDays - 1].path);
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(JournalFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.vault != oldWidget.vault) {
      _sources.clear();
      _loadedPaths.clear();
      _visibleDays = 1;
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  /// Newest day first.
  ///
  /// Keyed on the day, never the path: a daily whose header omitted `date:`
  /// used to fall back to `daily/2026/08/...`, and `d` sorts above `2` — so a
  /// handful of undated notes pushed *today* six entries down a feed that
  /// loads one day at a time. The scanner now derives the day from the path,
  /// and this fallback keeps a stray null from ever outranking a real day.
  List<NoteRef> _days() {
    if (identical(_daysIndex, widget.index) && _cachedDays != null) {
      return _cachedDays!;
    }
    final previous = {
      for (final day in _cachedDays ?? const <NoteRef>[]) day.path: day,
    };
    _daysIndex = widget.index;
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
        _loadedPaths.remove(entry.key);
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
    final existing = _sources.remove(day.path);
    if (existing != null) {
      _sources[day.path] = existing;
      _buildingSourcePaths.add(day.path);
      return existing;
    }
    late final Future<String> source;
    source = () async {
      try {
        return await widget.vault!.storage.readText(day.path);
      } finally {
        if (identical(_sources[day.path], source)) {
          _loadedPaths.add(day.path);
        }
      }
    }();
    _sources[day.path] = source;
    _buildingSourcePaths.add(day.path);
    _scheduleSourceTrim();
    return source;
  }

  void _scheduleSourceTrim() {
    if (_sourceTrimScheduled) return;
    _sourceTrimScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sourceTrimScheduled = false;
      if (!mounted) return;
      _activeSourcePaths = _buildingSourcePaths;
      _buildingSourcePaths = {};
      while (_sources.length > _sourceCacheLimit) {
        final candidate = _sources.keys.firstWhere(
          (path) => !_activeSourcePaths.contains(path),
          orElse: () => '',
        );
        if (candidate.isEmpty) break;
        _sources.remove(candidate);
        _loadedPaths.remove(candidate);
      }
    });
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

  // Grows the window by one day at a time as the user nears the bottom of
  // the loaded content. `_growing` blocks re-entry until the frame that
  // applied the growth has actually rendered, so a burst of scroll events
  // (or the extra height the new day adds) can't trigger a second grow for
  // the same trigger.
  void _onScroll() {
    if (_growing || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.extentAfter >= 600) return;
    // The previous growth must be laid out before the next one: a freshly
    // added day renders as a tiny pending row at first, so "near the bottom"
    // stays true for several notifications and one fling would cascade
    // through many days. Once the day's content lands, maxScrollExtent jumps
    // past the latch and normal scrolling re-arms growth.
    if (position.maxScrollExtent <= _extentAtGrow + 1) return;
    final days = _days();
    if (_visibleDays >= days.length) return;
    if (!_lastVisibleLoaded(days)) return;
    _growing = true;
    _extentAtGrow = position.maxScrollExtent;
    setState(() => _visibleDays += 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _growing = false);
  }

  // Viewport bootstrap: a short "today" note may not fill the screen, so
  // there is nothing to scroll and `_onScroll` never fires. After each frame,
  // grow by one more day only while the list still isn't scrollable AND more
  // days remain — both conditions are re-checked every iteration, so this
  // terminates as soon as either goes false instead of free-running.
  void _scheduleBootstrapCheck() {
    if (_bootstrapping) return;
    _bootstrapping = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bootstrapping = false;
      if (!mounted || !_scroll.hasClients) return;
      final days = _days();
      final canScroll = _scroll.position.maxScrollExtent > 0;
      final hasMore = _visibleDays < days.length;
      if (canScroll || !hasMore) return;
      if (!_lastVisibleLoaded(days)) {
        // Content still loading may yet fill the viewport; re-check after it
        // lands (the FutureBuilder's completion schedules a frame).
        _scheduleBootstrapCheck();
        return;
      }
      setState(() => _visibleDays += 1);
      _scheduleBootstrapCheck();
    });
  }

  @override
  Widget build(BuildContext context) {
    _buildingSourcePaths = {};
    final days = _days();
    if (days.isEmpty) {
      return const AppEmptyState(
        icon: AppIcons.daily,
        title: 'No journal pages yet',
        hint: 'Write in Today and the day shows up here.',
      );
    }
    final visible = min(_visibleDays, days.length);
    final hasMore = visible < days.length;
    _scheduleBootstrapCheck();
    return ListView.builder(
      key: const PageStorageKey('journal-feed'),
      controller: _scroll,
      itemCount: visible + (hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= visible) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: kSpace24),
            child: Center(child: LoadingIndicator()),
          );
        }
        final day = days[index];
        final source = day.path.isEmpty ? Future.value('') : _sourceFor(day);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('journal-day-${_dayKey(day)}'),
                onTap: day.path.isEmpty
                    ? null
                    : () => widget.onOpenPath(day.path),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: kSpace16,
                    vertical: kSpace12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              day.date == null
                                  ? day.title
                                  : humanDate(DateTime.parse(day.date!)),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                      // Collapsed: a term of recurring classes used to bury the
                      // day's own text under a screen of rows.
                      if (_eventsOn(_dayKey(day)) case final events
                          when events.isNotEmpty)
                        ExpansionTile(
                          // Own storage slot: unkeyed, it read a sibling scroll
                          // offset (double) as its bool and every day turned grey.
                          key: PageStorageKey('journal-agenda-${_dayKey(day)}'),
                          dense: true,
                          tilePadding: EdgeInsets.zero,
                          shape: const Border(),
                          title: Text('Agenda · ${events.length}'),
                          children: [for (final e in events) _eventRow(e)],
                        ),
                      const Divider(),
                      FutureBuilder<String>(
                        future: source,
                        builder: (context, snapshot) {
                          if (day.path.isEmpty) return const SizedBox.shrink();
                          if (snapshot.hasError) {
                            return ListTile(
                              leading: const Icon(Icons.error_outline),
                              title: const Text('Could not read this day.'),
                              trailing: TextButton(
                                onPressed: () => setState(() {
                                  _sources.remove(day.path);
                                  _loadedPaths.remove(day.path);
                                }),
                                child: const Text('Retry'),
                              ),
                            );
                          }
                          if (!snapshot.hasData) {
                            return const LinearProgressIndicator();
                          }
                          if (AnthorumDocument.parse(
                            snapshot.data!,
                          ).visibleText.trim().isEmpty) {
                            return TextButton.icon(
                              onPressed: () => widget.onOpenPath(day.path),
                              icon: const Icon(AppIcons.edit),
                              label: const Text('Start writing…'),
                            );
                          }
                          return AnthorumReadView(
                            source: snapshot.data!,
                            foldScope: day.path,
                            taskBuilder: (source) {
                              final parsed = taskFromSource(
                                source,
                                notePath: day.path,
                              );
                              final task =
                                  _tasksByNote[day.path]?[parsed.id] ?? parsed;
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
                          );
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
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
          ],
        );
      },
    );
  }
}
