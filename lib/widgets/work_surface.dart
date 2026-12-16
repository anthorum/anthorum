import '../github/github_client.dart';
import 'dart:async';
import 'package:anthorum_core/anthorum_core.dart'
    show VaultStorage, Board, queryNeedles, containsAnyNeedle;
import 'whiteboard.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'agenda_timeline.dart';
import 'app_icons.dart';
import 'entity_tree.dart';
import 'screenshot_strip.dart';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../controlled_editor.dart' show localTime;
import '../article_jobs.dart';
import 'calendar_tab.dart';
import 'constants.dart';
import 'ds/app_section.dart';
import 'ds/app_tile.dart';
import 'ds/edge_fade.dart';
import 'ds/library_toolbar.dart';
import 'ds/app_empty_state.dart';
import 'date_format.dart';
import 'property_select_chip.dart';
import 'task_row.dart';
import 'task_agenda.dart';
import 'today_dock.dart';
import 'today_sheet.dart';
import 'ds/app_sheet.dart';
import 'debounced_search_paths.dart';
export 'task_agenda.dart' show isTaskInTodayAgenda, isTaskOverdue;

class WorkSurface extends StatelessWidget {
  const WorkSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(kSpace16, kSpace8, kSpace16, kSpace16),
      child: child,
    ),
  );
}

/// Continue-reading is for articles only: entities are often stored with
/// kind 'note' (created before their kind is rewritten), so allowing any
/// non-article kind lets them leak in.
bool continueReadingEligible(NoteRef note) => note.kind == 'article';

class TodayPage extends StatelessWidget {
  const TodayPage({
    super.key,
    this.events = const [],
    this.shownDay,
    this.onOpenDay,
    required this.tasks,
    required this.recent,
    required this.editor,
    required this.onOpenPath,
    required this.onSetStatus,
    this.onSetField,
    this.onReadPath,
    this.onAllTasks,
    this.notes = const {},
    this.indexing = false,
    this.typing = false,
    this.incomingView,
    this.incomingCount = 0,
    this.referencesView,
    this.referenceCount = 0,
  });

  final bool indexing;

  /// The keyboard is up: the editor gets the screen (the caller reads the
  /// inset above the Scaffold, which consumes it for its body).
  final bool typing;
  final VoidCallback? onAllTasks;
  final Map<String, NoteRef> notes;
  final List<CalendarItem> events;
  final DateTime? shownDay;
  final ValueChanged<DateTime>? onOpenDay;
  final List<TaskRef> tasks;
  final List<(NoteRef note, double progress)> recent;
  final Widget editor;
  final ValueChanged<String> onOpenPath;
  final Future<void> Function(TaskRef task, String status) onSetStatus;
  final Future<void> Function(TaskRef, String, String)? onSetField;
  final ValueChanged<String>? onReadPath;
  final Widget? incomingView;
  final int incomingCount;
  final Widget? referencesView;
  final int referenceCount;

  @override
  Widget build(BuildContext context) {
    final today = isoDay(shownDay ?? DateTime.now());
    final groups = TaskAgendaCache().resolve(tasks, notes, today);
    final agenda = groups
        .where((g) => g.key == 'today')
        .expand((g) => g.tasks)
        .toList();
    final overdue = groups
        .where((g) => g.key == 'overdue')
        .expand((g) => g.tasks)
        .toList();
    final todayEvents = events.where((e) => e.date == today).toList()
      ..sort(
        (a, b) => (a.start?.split('T').last ?? '9999').compareTo(
          b.start?.split('T').last ?? '9999',
        ),
      );
    final upcoming = events.where((e) => e.date.compareTo(today) > 0).toList()
      ..sort((a, b) {
        final order = a.date.compareTo(b.date);
        return order != 0
            ? order
            : (a.start?.split('T').last ?? '9999').compareTo(
                b.start?.split('T').last ?? '9999',
              );
      });
    final next = todayEvents.isEmpty ? upcoming.firstOrNull : null;
    final nextDay = next == null ? null : DateTime.parse(next.date);
    final nextStart = DateTime.tryParse(
      '${next?.date}T${next?.start?.split('T').last}',
    );
    final agendaCount = agenda.length + overdue.length + todayEvents.length;
    final agendaNext = nextDay == null
        ? null
        : 'Next: ${compactHumanDate(nextDay, now: nextDay).split(' ').first}';
    // Feed times are 'HH:MM' on the event's date or an ISO date-time.
    DateTime? at(String date, String? value) => value == null
        ? null
        : value.contains('T')
        ? DateTime.tryParse(value)?.toLocal()
        : DateTime.tryParse('${date}T$value');

    return Column(
      children: [
        Expanded(key: const ValueKey('today-editor'), child: editor),
        if (!typing)
          TodayDock(
            counts: {
              TodaySection.agenda: agendaCount,
              TodaySection.reading: recent.length,
              TodaySection.incoming: incomingCount,
              TodaySection.refs: referenceCount,
            },
            agendaNext: agendaNext,
            onOpen: (section) => showTodaySheet(
              context,
              initial: section,
              sections: {
                if (agendaCount > 0 || next != null)
                  TodaySection.agenda: (sheetContext) {
                    void openPath(String path) {
                      Navigator.of(sheetContext).pop();
                      onOpenPath(path);
                    }

                    Widget taskRow(TaskRef task) => TaskRow(
                      task: task,
                      onSetStatus: onSetStatus,
                      onSetField: onSetField,
                      onOpenPath: openPath,
                    );
                    final timed = [
                      for (final event in todayEvents)
                        if (at(event.date, event.start) case final start?)
                          AgendaEntry(
                            start: start,
                            end: at(event.date, event.end),
                            title: event.title,
                            detail: event.detail,
                            onTap: () => openPath(event.notePath),
                          ),
                    ];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (agendaCount == 0 && next != null)
                          ListTile(
                            title: Text(
                              'No classes · Next: ${compactHumanDate(nextDay!, now: nextDay)} ${nextStart == null ? '' : '${localTime(nextStart)} '}${next.title}',
                            ),
                            onTap: onOpenDay == null
                                ? null
                                : () {
                                    Navigator.of(sheetContext).pop();
                                    onOpenDay!(nextDay);
                                  },
                          ),
                        for (final event in todayEvents)
                          if (at(event.date, event.start) == null)
                            ListTile(
                              leading: const Icon(AppIcons.calendarEvent),
                              title: Text(event.title),
                              onTap: () => openPath(event.notePath),
                            ),
                        if (timed.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: kSpace8,
                            ),
                            child: AgendaTimeline(
                              entries: timed,
                              showNow: today == isoDay(DateTime.now()),
                            ),
                          ),
                        for (final task in agenda) taskRow(task),
                        if (overdue.isNotEmpty)
                          ExpansionTile(
                            key: const PageStorageKey('today-overdue'),
                            title: Text('Overdue · ${overdue.length}'),
                            children: [
                              for (final task in overdue) taskRow(task),
                            ],
                          ),
                        if (onAllTasks != null)
                          ListTile(
                            title: const Text('All tasks →'),
                            // Close the sheet first: the task list opened
                            // under it (AU.3).
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              onAllTasks!();
                            },
                          ),
                      ],
                    );
                  },
                if (recent.isNotEmpty)
                  TodaySection.reading: (sheetContext) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (note, progress) in recent)
                        Card(
                          margin: const EdgeInsets.symmetric(
                            horizontal: kSpace12,
                            vertical: kSpace4,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            leading: const Icon(AppIcons.read),
                            title: Text(
                              note.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: LinearProgressIndicator(value: progress),
                            trailing: Text('${(progress * 100).round()}%'),
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              (onReadPath ?? onOpenPath)(note.path);
                            },
                          ),
                        ),
                    ],
                  ),
                if (incomingCount > 0)
                  TodaySection.incoming: (_) => incomingView!,
                if (referenceCount > 0)
                  TodaySection.refs: (_) => referencesView!,
              },
            ),
          ),
      ],
    );
  }
}

class _PrimaryTasksView extends StatefulWidget {
  const _PrimaryTasksView({
    required this.tasks,
    required this.notes,
    required this.indexing,
    required this.onOpenPath,
    required this.onSetStatus,
    this.onSetField,
    this.searchOpen = false,
  });

  final bool searchOpen;
  final List<TaskRef> tasks;
  final Map<String, NoteRef> notes;
  final bool indexing;
  final ValueChanged<String> onOpenPath;
  final Future<void> Function(TaskRef task, String status) onSetStatus;
  final Future<void> Function(TaskRef, String, String)? onSetField;

  @override
  State<_PrimaryTasksView> createState() => _PrimaryTasksViewState();
}

class _PrimaryTasksViewState extends State<_PrimaryTasksView> {
  final _cache = TaskAgendaCache();
  final _expanded = <String>{};
  TaskAgendaFilter _filter = TaskAgendaFilter.open;
  String? _project;
  String _search = '';
  final _query = TextEditingController();
  List<TaskAgendaGroup> _groups = const [];
  Timer? _dayTimer;
  late String _today;

  @override
  void initState() {
    super.initState();
    _refresh();
    _scheduleDay();
  }

  void _scheduleDay() {
    final now = DateTime.now();
    _dayTimer = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        if (!mounted) return;
        setState(_refresh);
        _scheduleDay();
      },
    );
  }

  @override
  void didUpdateWidget(covariant _PrimaryTasksView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchOpen && !widget.searchOpen) {
      _query.clear();
      _search = '';
    }
    _refresh();
  }

  void _refresh() {
    _today = isoDay(DateTime.now());
    final groups = _cache.resolve(widget.tasks, widget.notes, _today);
    if (!_cache.projects.contains(_project)) _project = null;
    _groups = filterTaskAgenda(groups, _filter, _project, _search);
  }

  @override
  void dispose() {
    _query.dispose();
    _dayTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      LibraryToolbar(
        controller: _query,
        showSearch: widget.searchOpen,
        searchKey: const Key('tasks-search'),
        hintText: 'Search task text',
        onChanged: (value) => setState(() {
          _search = value;
          _refresh();
        }),
        chips: [
          for (final filter in TaskAgendaFilter.values)
            LibraryFilterChip(
              label: switch (filter) {
                TaskAgendaFilter.open => 'Open',
                TaskAgendaFilter.done => 'Done',
                TaskAgendaFilter.all => 'All',
              },
              selected: _filter == filter,
              onSelected: (_) => setState(() {
                _filter = filter;
                _refresh();
              }),
            ),
        ],
        // The project filter sits at the chip row's end, not on a row of its
        // own above the list (persona night N-014, D-005).
        chipsTrailing: [
          if (_cache.projects.isNotEmpty)
            PopupMenuButton<String>(
              key: const Key('tasks-project'),
              tooltip: 'Project: ${_project ?? 'All projects'}',
              initialValue: _project ?? '',
              icon: Icon(
                _project == null ? AppIcons.folder : Icons.folder,
                size: kIcon,
                color: _project == null
                    ? null
                    : Theme.of(context).colorScheme.primary,
              ),
              onSelected: (value) => setState(() {
                _project = value.isEmpty ? null : value;
                _refresh();
              }),
              itemBuilder: (_) => [
                const PopupMenuItem(value: '', child: Text('All projects')),
                for (final project in _cache.projects)
                  PopupMenuItem(value: project, child: Text(project)),
              ],
            ),
        ],
      ),
      Expanded(
        child: CustomScrollView(
          slivers: [
            if (_groups.isEmpty)
              SliverToBoxAdapter(
                child: AppEmptyState(
                  icon: Icons.checklist,
                  loading: widget.indexing,
                  title: widget.indexing ? 'Indexing…' : 'No matching tasks',
                  hint: 'Try another search or filter.',
                ),
              ),
            for (final group in _groups) ...[
              if (group.key.startsWith('upcoming:') &&
                  group ==
                      _groups.firstWhere((g) => g.key.startsWith('upcoming:')))
                const SliverToBoxAdapter(
                  child: AppSectionHeader(title: 'Upcoming'),
                ),
              if ((group.key.startsWith('project:') ||
                      group.key.startsWith('note:')) &&
                  group ==
                      _groups.firstWhere(
                        (g) =>
                            g.key.startsWith('project:') ||
                            g.key.startsWith('note:'),
                      ))
                const SliverToBoxAdapter(
                  child: AppSectionHeader(title: 'No date'),
                ),
              if (group.key.startsWith('journal:') &&
                  group ==
                      _groups.firstWhere((g) => g.key.startsWith('journal:')))
                const SliverToBoxAdapter(
                  child: AppSectionHeader(title: 'From journal'),
                ),
              SliverToBoxAdapter(
                child: AppSectionHeader(
                  title: group.title,
                  count: group.tasks.length,
                  trailing: group.collapsed
                      ? Icon(
                          _expanded.contains(group.key)
                              ? Icons.expand_less
                              : Icons.expand_more,
                        )
                      : null,
                  onTap: group.collapsed
                      ? () => setState(() {
                          if (!_expanded.add(group.key)) {
                            _expanded.remove(group.key);
                          }
                        })
                      : null,
                ),
              ),
              if (!group.collapsed || _expanded.contains(group.key))
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => TaskRow(
                      task: group.tasks[i],
                      onSetStatus: widget.onSetStatus,
                      onSetField: widget.onSetField,
                      onOpenPath: widget.onOpenPath,
                      subtitle:
                          group.key.startsWith('journal:') &&
                              journalTaskDay(group.tasks[i], widget.notes) !=
                                  null
                          ? monthDay(
                              journalTaskDay(group.tasks[i], widget.notes)!,
                            )
                          : group.tasks[i].project,
                    ),
                    childCount: group.tasks.length,
                  ),
                ),
            ],
            // clear of New, so the last task's menu stays tappable (persona
            // roles 2026-12-16)
            const SliverToBoxAdapter(child: SizedBox(height: kFabClearance)),
          ],
        ),
      ),
    ],
  );
}

class LibraryView extends StatelessWidget {
  const LibraryView({
    super.key,
    required this.index,
    this.pagedNotes,
    this.initialTab = 0,
    this.searchOpen = false,
    this.searchReady = true,
    this.searchRevision = 0,
    this.onTabChanged,
    this.articleJobs = const [],
    required this.calendar,
    required this.dayMarks,
    this.indexing = false,
    required this.progressByPath,
    required this.onOpenPath,
    required this.onOpenDay,
    required this.onSetTaskStatus,
    this.onSetTaskField,
    required this.onSetReadStatus,
    required this.onSetRelevance,
    required this.onCreateNote,
    required this.onCreateEntity,
    required this.onImportMarkdownArticles,
    required this.onReadPath,
    required this.onDeleteArticle,
    this.audioShelf,
    this.imageResolver,
    this.noteToCluster = const {},
    this.shelfPrefs = const {},
    this.favoriteIds = const [],
    this.recentPaths = const [],
    this.onShelfPrefsChanged,
    this.boardStorage,
    this.boardsController,
    this.onBoardsTab,
    this.githubClient,
    this.onOpenColumns,
    this.onOpenKindTable,
    this.boardDeviceId = 'unknown',
    this.searchPaths,
    this.showArticles = true,
  });

  /// The Articles tab belongs to the Research extension (CX.3). Tab numbers
  /// in [initialTab] and [onTabChanged] stay the same with it hidden:
  /// 0 Notes, 1 Articles, 2 Screenshots, 3 Tasks, 4 Calendar, 5 Audio,
  /// 6 Boards.
  final bool showArticles;

  /// Paths of notes whose text matches a query (the global Search index).
  final Future<Set<String>> Function(String query)? searchPaths;
  final Future<GitHubClient> Function()? githubClient;
  final bool searchOpen;
  final bool searchReady;
  final int searchRevision;
  final VaultStorage? boardStorage;
  final BoardsTabController? boardsController;

  /// Called with true when the Boards tab becomes the selected tab, false otherwise.
  final ValueChanged<bool>? onBoardsTab;
  final void Function(BuildContext, Board)? onOpenColumns;
  final ValueChanged<String>? onOpenKindTable;
  final String boardDeviceId;
  final Future<Uint8List?> Function(String)? imageResolver;
  final int initialTab;
  final ValueChanged<int>? onTabChanged;
  final VaultIndex? index;
  final List<NoteRef>? pagedNotes;
  final List<ArticleJob> articleJobs;

  /// Derived once per index by the controller, not per build.
  final List<CalendarItem> calendar;
  final ({Set<String> daily, Set<String> refs}) dayMarks;
  final bool indexing;
  final Map<String, double> progressByPath;
  final Map<String, String> noteToCluster;
  final Map<String, String> shelfPrefs;
  final List<String> favoriteIds;
  final List<String> recentPaths;
  final ValueChanged<Map<String, String>>? onShelfPrefsChanged;
  final ValueChanged<String> onOpenPath;
  final ValueChanged<DateTime> onOpenDay;
  final Future<void> Function(TaskRef task, String status) onSetTaskStatus;
  final Future<void> Function(TaskRef, String, String)? onSetTaskField;
  final Future<void> Function(NoteRef note, String status) onSetReadStatus;
  final Future<void> Function(NoteRef note, String relevance) onSetRelevance;
  final ValueChanged<String> onCreateNote;
  final VoidCallback onCreateEntity;
  final Future<void> Function() onImportMarkdownArticles;
  final ValueChanged<String> onReadPath;
  final Future<void> Function(NoteRef note) onDeleteArticle;

  /// Builds the Audio tab; null (e.g. filtered sub-views) hides the tab.
  final Widget Function(List<NoteRef> notes)? audioShelf;

  /// The tab numbers shown, in order (see [showArticles]).
  List<int> get _tabs => [
    0,
    if (showArticles) 1,
    2,
    3,
    4,
    if (audioShelf != null) 5,
    if (boardStorage != null) 6,
  ];

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: _tabs.length,
    initialIndex: _tabs.contains(initialTab) ? _tabs.indexOf(initialTab) : 0,
    child: Builder(
      builder: (context) {
        void changed(int position) {
          final tab = _tabs[position];
          onTabChanged?.call(tab);
          onBoardsTab?.call(tab == 6);
        }

        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth == 0 &&
                notification is ScrollEndNotification) {
              changed(DefaultTabController.of(context).index);
            }
            return false;
          },
          child: Column(
            children: [
              // The fade says the tabs go on past the edge (persona night
              // N-007: 1 dp of the last tab showed at 1.5x text).
              EdgeFade(
                child: TabBar(
                  onTap: changed,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [
                    const Tab(text: 'Notes'),
                    if (showArticles) const Tab(text: 'Articles'),
                    const Tab(text: 'Screenshots'),
                    const Tab(text: 'Tasks'),
                    const Tab(text: 'Calendar'),
                    if (audioShelf != null) const Tab(text: 'Audio'),
                    if (boardStorage != null) const Tab(text: 'Boards'),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _UnifiedNotesView(
                      searchOpen: searchOpen,
                      // No Articles tab: articles list under Notes instead
                      // (persona journey J-003).
                      listArticles: !showArticles,
                      index: index,
                      pagedNotes: pagedNotes,
                      favoriteIds: favoriteIds,
                      recentPaths: recentPaths,
                      indexing: indexing,
                      // An article listed here opens to read, as from the
                      // Articles tab: text size and reading settings
                      // (persona role round 2026-12-16, mama_03).
                      onOpenPath: (path) =>
                          index?.notesByPath[path]?.kind == 'article'
                          ? onReadPath(path)
                          : onOpenPath(path),
                      onCreateNote: onCreateNote,
                      onCreateEntity: onCreateEntity,
                      shelfPrefs: shelfPrefs,
                      onShelfPrefsChanged: onShelfPrefsChanged,
                      onOpenKindTable: onOpenKindTable,
                      searchReady: searchReady,
                    ),
                    if (showArticles)
                      _ArticlesShelf(
                        searchPaths: searchPaths,
                        searchReady: searchReady,
                        searchRevision: searchRevision,
                        searchOpen: searchOpen,
                        articleJobs: articleJobs,
                        index: index,
                        pagedNotes: pagedNotes,
                        indexing: indexing,
                        progressByPath: progressByPath,
                        onReadPath: onReadPath,
                        onSetReadStatus: onSetReadStatus,
                        onSetRelevance: onSetRelevance,
                        onDeleteArticle: onDeleteArticle,
                        onImportMarkdownArticles: onImportMarkdownArticles,
                        noteToCluster: noteToCluster,
                        shelfPrefs: shelfPrefs,
                        onShelfPrefsChanged: onShelfPrefsChanged,
                      ),
                    _ArticlesShelf(
                      searchPaths: searchPaths,
                      searchOpen: searchOpen,
                      kind: 'screenshot',
                      searchReady: searchReady,
                      searchRevision: searchRevision,
                      imageResolver: imageResolver,
                      index: index,
                      pagedNotes: pagedNotes,
                      indexing: indexing,
                      progressByPath: progressByPath,
                      onReadPath: onReadPath,
                      onSetReadStatus: onSetReadStatus,
                      onSetRelevance: onSetRelevance,
                      onDeleteArticle: onDeleteArticle,
                      onImportMarkdownArticles: onImportMarkdownArticles,
                      noteToCluster: noteToCluster,
                      shelfPrefs: shelfPrefs,
                      onShelfPrefsChanged: onShelfPrefsChanged,
                    ),
                    _PrimaryTasksView(
                      searchOpen: searchOpen,
                      tasks: index?.tasks ?? const <TaskRef>[],
                      notes: index?.notesByPath ?? const <String, NoteRef>{},
                      indexing: indexing,
                      onSetStatus: onSetTaskStatus,
                      onSetField: onSetTaskField,
                      onOpenPath: onOpenPath,
                    ),
                    CalendarTab(
                      onSetStatus: onSetTaskStatus,
                      onSetField: onSetTaskField,
                      imageResolver: imageResolver,
                      index: index,
                      calendar: calendar,
                      dayMarks: dayMarks,
                      indexing: indexing,
                      onOpenPath: onOpenPath,
                      onOpenDay: onOpenDay,
                    ),
                    if (audioShelf != null)
                      Padding(
                        // shortcut: a fixed gap above New, not an in-list padding.
                        padding: const EdgeInsets.only(bottom: kFabClearance),
                        child: audioShelf!(
                          pagedNotes ?? index?.notes ?? const <NoteRef>[],
                        ),
                      ),
                    if (boardStorage != null)
                      BoardsTab(
                        storage: boardStorage!,
                        githubClient: githubClient,
                        onOpenColumns: onOpenColumns,
                        deviceId: boardDeviceId,
                        index: index,
                        onOpenPath: onOpenPath,
                        imageResolver: imageResolver,
                        controller: boardsController,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// The unified primary list: notes, projects, and entities together, sliced
/// by kind-tag filter chips instead of the old Notes/Projects/Entities silo
/// tabs. Articles keep their own shelf (a reading-triage view, not a filter)
/// and daily notes live in Journal/Calendar, so both stay out of "All" —
/// each remains reachable via its chip.
class _UnifiedNotesView extends StatefulWidget {
  const _UnifiedNotesView({
    required this.index,
    this.pagedNotes,
    required this.favoriteIds,
    required this.recentPaths,
    required this.indexing,
    required this.onOpenPath,
    required this.onCreateNote,
    required this.onCreateEntity,
    required this.shelfPrefs,
    required this.onShelfPrefsChanged,
    required this.onOpenKindTable,
    this.searchOpen = false,
    this.searchReady = true,
    this.listArticles = false,
  });

  final bool searchOpen;
  final bool searchReady;

  /// Lists articles with the notes, for when the Articles tab is hidden.
  final bool listArticles;
  final Map<String, String> shelfPrefs;
  final ValueChanged<Map<String, String>>? onShelfPrefsChanged;
  final VaultIndex? index;
  final List<NoteRef>? pagedNotes;
  final List<String> favoriteIds;
  final List<String> recentPaths;
  final bool indexing;
  final ValueChanged<String> onOpenPath;
  final ValueChanged<String> onCreateNote;
  final VoidCallback onCreateEntity;
  final ValueChanged<String>? onOpenKindTable;

  @override
  State<_UnifiedNotesView> createState() => _UnifiedNotesViewState();
}

class _UnifiedNotesViewState extends State<_UnifiedNotesView> {
  String? _kind;
  String? _collection;
  late bool _tree = widget.shelfPrefs['notes.view'] == 'tree';
  final _query = TextEditingController();

  @override
  void didUpdateWidget(covariant _UnifiedNotesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchOpen && !widget.searchOpen) _query.clear();
    final source =
        widget.pagedNotes ?? widget.index?.notes ?? const <NoteRef>[];
    if (_collection == 'favorites' &&
        !source.any((note) => widget.favoriteIds.contains(note.id))) {
      _collection = null;
    } else if (_collection == 'recent' &&
        !source.any((note) => widget.recentPaths.contains(note.path))) {
      _collection = null;
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source =
        widget.pagedNotes ?? widget.index?.notes ?? const <NoteRef>[];
    final all = source.where((note) => note.kind != 'daily').toList();
    final byId = {for (final note in source) note.id: note};
    final byPath = {for (final note in source) note.path: note};
    final favorites = widget.favoriteIds
        .map((id) => byId[id])
        .whereType<NoteRef>()
        .toList();
    final recent = widget.recentPaths
        .map((path) => byPath[path])
        .whereType<NoteRef>()
        .toList();
    final kinds = {for (final note in all) note.kind}
      ..remove('note')
      ..remove('screenshot');
    final chips = kinds.toList()..sort();
    final selected = _kind;
    final needles = queryNeedles(_query.text);
    final searching = !widget.searchReady && needles.isNotEmpty;
    final collection = _collection == 'favorites' ? favorites : recent;
    final notes = (_collection == null ? all : collection).where((note) {
      if (!containsAnyNeedle(note.title, needles)) return false;
      if (_collection != null) return true;
      if (selected != null) return note.kind == selected;
      return (widget.listArticles || note.kind != 'article') &&
          note.kind != 'screenshot';
    }).toList();
    if (_collection == null) {
      notes.sort((a, b) => a.title.compareTo(b.title));
    }
    // The tree groups pages under their entities; with no entity kinds,
    // favorites or recents there is nothing to group, and the toggle would
    // stand alone on a row of its own.
    final treeOffered =
        widget.searchOpen ||
        favorites.isNotEmpty ||
        recent.isNotEmpty ||
        chips.isNotEmpty;
    final tree = _tree && treeOffered;
    return Column(
      children: [
        LibraryToolbar(
          controller: _query,
          showSearch: widget.searchOpen,
          searchKey: const Key('notes-search'),
          hintText: 'Search notes',
          onChanged: (_) => setState(() {}),
          chips: [
            if (favorites.isNotEmpty)
              LibraryFilterChip(
                key: const Key('notes-favorites'),
                icon: Icons.star_outline,
                label: 'Favorites',
                count: favorites.length,
                selected: _collection == 'favorites',
                onSelected: (_) => setState(() {
                  _kind = null;
                  _collection = _collection == 'favorites' ? null : 'favorites';
                }),
              ),
            if (recent.isNotEmpty)
              LibraryFilterChip(
                key: const Key('notes-recent'),
                icon: Icons.history,
                label: 'Recent',
                count: recent.length,
                selected: _collection == 'recent',
                onSelected: (_) => setState(() {
                  _kind = null;
                  _collection = _collection == 'recent' ? null : 'recent';
                }),
              ),
            for (final kind in chips)
              LibraryFilterChip(
                icon: iconForKind(kind),
                label: pluralLabelForKind(kind) == 'Entity'
                    ? kind
                    : pluralLabelForKind(kind),
                count: all.where((note) => note.kind == kind).length,
                selected: selected == kind,
                onSelected: (_) => setState(() {
                  _collection = null;
                  _kind = selected == kind ? null : kind;
                }),
              ),
          ],
          chipsTrailing: [
            if (selected != null && widget.onOpenKindTable != null)
              TextButton.icon(
                key: const Key('notes-kind-table'),
                icon: const Icon(Icons.table_chart_outlined),
                label: const Text('Open database'),
                onPressed: () => widget.onOpenKindTable!(selected),
              ),
            if (treeOffered)
              EntityTreeToggle(
                tree: _tree,
                onChanged: (value) {
                  setState(() => _tree = value);
                  widget.onShelfPrefsChanged?.call({
                    'notes.view': value ? 'tree' : 'list',
                  });
                },
              ),
          ],
        ),
        Expanded(
          child: notes.isEmpty
              ? AppEmptyState(
                  icon: Icons.description_outlined,
                  loading: widget.indexing || searching,
                  title: widget.indexing
                      ? 'Indexing…'
                      : searching
                      ? 'Indexing search…'
                      : needles.isNotEmpty
                      ? 'Nothing matches'
                      : 'No notes yet',
                  hint: needles.isNotEmpty
                      ? 'Try another search or filter.'
                      : 'Create a note or entity to get started.',
                  primaryAction: FilledButton(
                    onPressed: () => widget.onCreateNote(_kind ?? 'note'),
                    child: const Text('New note'),
                  ),
                  secondaryAction: OutlinedButton(
                    onPressed: widget.onCreateEntity,
                    child: const Text('New person or place'),
                  ),
                )
              : tree && _collection == null
              ? ListView(
                  padding: const EdgeInsets.only(bottom: kFabClearance),
                  children: [
                    EntityTree(
                      nodes: buildEntityTree(
                        all,
                        notes.map((n) => n.path).toSet(),
                      ),
                      expand: needles.isNotEmpty || selected != null,
                      onOpen: widget.onOpenPath,
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: kFabClearance),
                  itemCount: notes.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final note = notes[i];
                    final isEntity = !structuralNoteKinds.contains(note.kind);
                    return AppTile(
                      flat: true,
                      chevron: true,
                      // Shared kind→icon map so a person reads as a person here too.
                      icon: iconForKind(note.kind),
                      title: note.title,
                      subtitle: isEntity
                          ? [
                              note.kind,
                              if (note.aliases.isNotEmpty)
                                note.aliases.join(', '),
                            ].join(' · ')
                          : null,
                      onTap: () => widget.onOpenPath(note.path),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// The Articles tab as a reading shelf: status filter (Inbox/Reading/Read),
/// search, sort, and metadata-based grouping over the indexed articles.
/// All state is derived in-memory from [VaultIndex]; only the status property
/// write goes back to disk (via [onSetReadStatus]).
class _ArticlesShelf extends StatefulWidget {
  const _ArticlesShelf({
    this.kind = 'article',
    this.imageResolver,
    required this.index,
    this.pagedNotes,
    this.articleJobs = const [],
    required this.indexing,
    required this.progressByPath,
    required this.onReadPath,
    required this.onSetReadStatus,
    required this.onSetRelevance,
    required this.onDeleteArticle,
    required this.onImportMarkdownArticles,
    this.noteToCluster = const {},
    required this.shelfPrefs,
    required this.onShelfPrefsChanged,
    this.searchOpen = false,
    this.searchPaths,
    this.searchReady = true,
    this.searchRevision = 0,
  });

  final bool searchReady;
  final int searchRevision;

  final Future<Set<String>> Function(String query)? searchPaths;
  final bool searchOpen;
  final String kind;
  final Future<Uint8List?> Function(String)? imageResolver;
  final VaultIndex? index;
  final List<NoteRef>? pagedNotes;
  final List<ArticleJob> articleJobs;
  final bool indexing;
  final Map<String, double> progressByPath;
  final Map<String, String> noteToCluster;
  final Map<String, String> shelfPrefs;
  final ValueChanged<Map<String, String>>? onShelfPrefsChanged;
  final ValueChanged<String> onReadPath;
  final Future<void> Function(NoteRef note, String status) onSetReadStatus;
  final Future<void> Function(NoteRef note, String relevance) onSetRelevance;
  final Future<void> Function(NoteRef note) onDeleteArticle;
  final Future<void> Function() onImportMarkdownArticles;

  @override
  State<_ArticlesShelf> createState() => _ArticlesShelfState();
}

class _ArticlesShelfState extends State<_ArticlesShelf> {
  final _query = TextEditingController();
  late final _textHits = DebouncedSearchPaths(
    search: widget.searchPaths,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );
  String? statusFilter;
  String? relevanceFilter;
  String? categoryFilter;
  String sort = 'recent';
  String groupBy = 'none';

  @override
  void didUpdateWidget(covariant _ArticlesShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchOpen && !widget.searchOpen) {
      _query.clear();
      _textHits.update('');
    }
    // The index finished after the query was typed: ask again.
    if ((widget.searchReady && !oldWidget.searchReady ||
            widget.searchRevision != oldWidget.searchRevision) &&
        _query.text.trim().isNotEmpty) {
      _textHits.update(_query.text);
    }
  }

  @override
  void initState() {
    super.initState();
    // Hydrate persisted choices. Screenshot keys are namespaced because the
    // vault's shelf prefs map is shared with the articles shelf.
    statusFilter = _pref('status');
    relevanceFilter = _pref('relevance');
    sort = _pref('sort') ?? 'recent';
    groupBy = _pref('group') ?? 'none';
  }

  String get _prefix => screenshots ? 'screenshots.' : '';

  String? _pref(String key) {
    final value = widget.shelfPrefs['$_prefix$key'];
    return value == null || value.isEmpty ? null : value;
  }

  /// Persist the current filter/sort/group so they survive an app restart.
  /// Sends only this shelf's keys; the owner merges them into the vault map.
  void _persist() => widget.onShelfPrefsChanged?.call({
    '${_prefix}status': statusFilter ?? '',
    '${_prefix}relevance': relevanceFilter ?? '',
    '${_prefix}sort': sort,
    '${_prefix}group': groupBy,
  });

  static const _sortLabels = {
    'recent': 'Recently updated',
    'progress': 'Reading progress',
    'title': 'Title',
    'relevance': 'Relevance',
  };
  static const _groupLabels = {
    'none': 'No grouping',
    'tag': 'Group by tag',
    'year': 'Group by year',
    'source': 'Group by source',
    'cluster': 'Group by cluster',
  };

  static const _categoryIcons = {
    'music-concert': Icons.music_note,
    'event-nightlife': Icons.celebration,
    'food-restaurant': Icons.restaurant,
    'drink-bar': Icons.local_bar,
    'fashion-bags': Icons.shopping_bag,
    'shopping-product': Icons.shopping_cart,
    'travel-place': Icons.flight,
    'art-design': Icons.palette,
    'film-tv': Icons.movie,
    'books': Icons.menu_book,
    'tech-software': Icons.computer,
    'ai-ml': Icons.auto_awesome,
    'job-career': Icons.work,
    'education': Icons.school,
    'sport-fitness': Icons.fitness_center,
    'health': Icons.favorite,
    'home-interior': Icons.home,
    'humor-meme': Icons.sentiment_very_satisfied,
    'chat-message': Icons.chat,
    'map-location': Icons.location_on,
    'other': Icons.category,
  };

  String? _category(NoteRef note) {
    final property = note.properties['category'];
    if (property is String && property.trim().isNotEmpty) {
      return property.trim().toLowerCase();
    }
    for (final tag in note.tags) {
      final category = tag.trim().toLowerCase();
      if (_categoryIcons.containsKey(category)) return category;
    }
    return null;
  }

  @override
  void dispose() {
    _textHits.dispose();
    _query.dispose();
    super.dispose();
  }

  /// Maps a note onto one of the five reading-triage stages
  /// (unread → skimmed → read → extracted → cited).
  bool get screenshots => widget.kind == 'screenshot';
  List<String> get statuses =>
      screenshots ? screenshotStatusOptions : articleStatusOptions;
  Map<String, String> get labels =>
      screenshots ? screenshotStatusLabels : articleStatusLabels;
  String _bucket(NoteRef note) => screenshots
      ? screenshotStatusStage(note.properties['status'] as String?)
      : articleStatusStage(note.properties['status'] as String?);

  /// high > medium > low > unrated, for the relevance sort.
  static int _relevanceRank(NoteRef note) =>
      switch (note.properties['relevance']) {
        'high' => 3,
        'medium' => 2,
        'low' => 1,
        _ => 0,
      };

  String? _source(NoteRef note) {
    if (screenshots) return note.properties['source_app'] as String?;
    final url = note.properties['url'] as String?;
    final host = url == null ? null : Uri.tryParse(url)?.host;
    if (host != null && host.isNotEmpty) return host;
    final name = note.properties['import_source_name'] as String?;
    return name == null || name.isEmpty ? null : name;
  }

  String _groupKey(NoteRef note) => switch (groupBy) {
    'category' => _category(note) ?? 'Uncategorized',
    'tag' => note.tags.isEmpty ? 'Untagged' : note.tags.first,
    'year' => _year(note),
    'month' =>
      note.date != null && note.date!.length >= 7
          ? note.date!.substring(0, 7)
          : 'Undated',
    'cluster' => widget.noteToCluster[note.path] ?? 'Uncategorized',
    _ => _source(note) ?? 'Unknown source',
  };

  String _year(NoteRef note) {
    final fromDate = note.date?.split('-').first;
    if (fromDate != null && fromDate.length == 4) return fromDate;
    final millis = note.modifiedMillis;
    if (millis != null) {
      return '${DateTime.fromMillisecondsSinceEpoch(millis).year}';
    }
    return 'Undated';
  }

  @override
  Widget build(BuildContext context) {
    final all = (widget.pagedNotes ?? widget.index?.notes ?? const <NoteRef>[])
        .where((note) => note.kind == widget.kind)
        .toList();
    final needles = queryNeedles(_query.text);
    bool has(String text) => containsAnyNeedle(text, needles);
    final searched = needles.isEmpty
        ? all
        : all
              .where(
                (note) =>
                    _textHits.paths.contains(note.path) ||
                    has(note.title) ||
                    note.tags.any(has) ||
                    has(_source(note) ?? '') ||
                    (screenshots && has(_screenshotTitle(note))) ||
                    (screenshots &&
                        has(
                          '${note.properties['source_app']} ${note.properties['keywords']}',
                        )),
              )
              .toList();
    final counts = {for (final stage in statuses) stage: 0};
    for (final note in searched) {
      counts[_bucket(note)] = (counts[_bucket(note)] ?? 0) + 1;
    }
    final categoryCounts = <String, int>{};
    if (screenshots) {
      for (final note in searched) {
        if (_category(note) case final category?) {
          categoryCounts[category] = (categoryCounts[category] ?? 0) + 1;
        }
      }
    }
    final topCategories = categoryCounts.keys.toList()
      ..sort((a, b) {
        final byCount = categoryCounts[b]!.compareTo(categoryCounts[a]!);
        return byCount == 0 ? a.compareTo(b) : byCount;
      });
    final categoryChips = topCategories.take(6).toList();
    if (categoryFilter != null && !categoryChips.contains(categoryFilter)) {
      categoryChips.add(categoryFilter!);
    }
    final filtered = searched.where((note) {
      if (screenshots &&
          categoryFilter != null &&
          _category(note) != categoryFilter) {
        return false;
      }
      if (statusFilter != null && _bucket(note) != statusFilter) return false;
      if (relevanceFilter != null &&
          note.properties['relevance'] != relevanceFilter) {
        return false;
      }
      return true;
    }).toList();
    filtered.sort(switch (sort) {
      'progress' => (a, b) => (widget.progressByPath[b.path] ?? 0).compareTo(
        widget.progressByPath[a.path] ?? 0,
      ),
      'title' => (a, b) => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
      'relevance' => (a, b) => _relevanceRank(b).compareTo(_relevanceRank(a)),
      _ => (a, b) => (b.modifiedMillis ?? 0).compareTo(a.modifiedMillis ?? 0),
    });
    final groups = <(String, List<NoteRef>)>[];
    if (groupBy == 'none') {
      groups.add(('', filtered));
    } else {
      final byKey = <String, List<NoteRef>>{};
      for (final note in filtered) {
        byKey.putIfAbsent(_groupKey(note), () => []).add(note);
      }
      final entries = byKey.entries.toList()
        ..sort((a, b) => b.value.length.compareTo(a.value.length));
      groups.addAll([for (final e in entries) (e.key, e.value)]);
    }

    // Most recently opened unfinished article, for the resume card. The
    // progress map preserves recents order (most recently opened first).
    NoteRef? continueNote;
    var continueProgress = 0.0;
    for (final entry in widget.progressByPath.entries) {
      if (entry.value <= 0 || entry.value >= 0.98) continue;
      final note = widget.index?.notesByPath[entry.key];
      if (note == null || note.kind != 'article') continue;
      continueNote = note;
      continueProgress = entry.value;
      break;
    }

    final statusChips = <(String?, String)>[
      (null, 'All'),
      for (final stage in statuses) (stage, labels[stage]!),
    ];
    return Column(
      children: [
        LibraryToolbar(
          controller: _query,
          showSearch: widget.searchOpen,
          searchKey: Key('${screenshots ? 'screenshots' : 'articles'}-search'),
          filtersKey: screenshots ? const Key('screenshots-filters') : null,
          hintText: 'Search ${screenshots ? 'screenshots' : 'articles'}',
          onChanged: (text) {
            _textHits.update(text);
            setState(() {});
          },
          trailing: [
            PopupMenuButton<String>(
              key: Key('${screenshots ? 'screenshots' : 'articles'}-sort'),
              tooltip: 'Sort: ${_sortLabels[sort]}',
              icon: const Icon(Icons.sort, size: kIcon),
              initialValue: sort,
              onSelected: (value) {
                setState(() => sort = value);
                _persist();
              },
              itemBuilder: (_) => [
                for (final entry in _sortLabels.entries)
                  PopupMenuItem(value: entry.key, child: Text(entry.value)),
              ],
            ),
            PopupMenuButton<String>(
              key: Key('${screenshots ? 'screenshots' : 'articles'}-group'),
              tooltip:
                  'Grouping: ${groupBy == 'category' ? 'Group by category' : _groupLabels[groupBy]}',
              icon: const Icon(Icons.view_agenda_outlined, size: kIcon),
              initialValue: groupBy,
              onSelected: (value) {
                setState(() => groupBy = value);
                _persist();
              },
              itemBuilder: (_) => [
                for (final entry
                    in (screenshots
                            ? const {
                                'none': 'No grouping',
                                'source': 'Group by source app',
                                'category': 'Group by category',
                                'month': 'Group by month',
                              }
                            : _groupLabels)
                        .entries)
                  PopupMenuItem(value: entry.key, child: Text(entry.value)),
              ],
            ),
          ],
          chips: [
            for (final (value, label) in statusChips)
              LibraryFilterChip(
                label: label,
                count: value == null ? searched.length : counts[value],
                selected: statusFilter == value,
                onSelected: (_) {
                  setState(() => statusFilter = value);
                  _persist();
                },
              ),
            if (screenshots)
              for (final category in categoryChips)
                LibraryFilterChip(
                  key: ValueKey('screenshot-category-$category'),
                  label: category,
                  count: categoryCounts[category] ?? 0,
                  selected: categoryFilter == category,
                  onSelected: (selected) => setState(
                    () => categoryFilter = selected ? category : null,
                  ),
                ),
            for (final (value, label) in <(String?, String)>[
              (null, 'Any relevance'),
              for (final r in relevanceOptions) (r, relevanceLabels[r]!),
            ])
              LibraryFilterChip(
                label: label,
                selected: relevanceFilter == value,
                onSelected: (_) {
                  setState(() => relevanceFilter = value);
                  _persist();
                },
              ),
          ],
        ),
        Expanded(
          child: screenshots
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    // One lazy list of headers and card rows. A SliverGrid per
                    // group built every group's first card even off-screen:
                    // hundreds of groups decoded hundreds of thumbnails (P30
                    // 290 -> 660 MB just opening the tab).
                    const spacing = 8.0;
                    final columns = math.max(
                      1,
                      ((constraints.maxWidth - 2 * kSpace4) / (180 + spacing))
                          .ceil(),
                    );
                    final rows = <Object>[
                      for (final (header, notes) in groups) ...[
                        if (header.isNotEmpty) '$header · ${notes.length}',
                        for (var i = 0; i < notes.length; i += columns)
                          notes.sublist(i, math.min(i + columns, notes.length)),
                      ],
                    ];
                    if (filtered.isEmpty) return _emptyState(all);
                    return ListView.builder(
                      padding: const EdgeInsets.all(
                        kSpace4,
                      ).copyWith(bottom: kFabClearance),
                      itemCount: rows.length,
                      itemBuilder: (context, i) => switch (rows[i]) {
                        final String header => AppSectionHeader(title: header),
                        final List<NoteRef> row => Padding(
                          padding: EdgeInsets.only(
                            bottom: i + 1 < rows.length ? spacing : 0,
                          ),
                          child: Row(
                            children: [
                              for (var c = 0; c < columns; c++) ...[
                                if (c > 0) const SizedBox(width: spacing),
                                Expanded(
                                  child: c < row.length
                                      ? AspectRatio(
                                          aspectRatio: 1,
                                          child: _screenshotCard(row[c]),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        ),
                        _ => const SizedBox.shrink(),
                      },
                    );
                  },
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: kFabClearance),
                  children: [
                    if (!screenshots)
                      ListTile(
                        key: const ValueKey('import-markdown-articles'),
                        leading: const Icon(Icons.file_upload_outlined),
                        title: const Text('Import Markdown articles'),
                        subtitle: const Text(
                          'Select one or more .md or .markdown files',
                        ),
                        onTap: () =>
                            unawaited(widget.onImportMarkdownArticles()),
                      ),
                    if (!screenshots)
                      for (final job in widget.articleJobs.where(
                        (job) => has('${job.title ?? ''} ${job.url}'),
                      ))
                        ListTile(
                          key: ValueKey(job.path),
                          leading: Icon(
                            job.status == 'processing'
                                ? Icons.hourglass_top
                                : AppIcons.queued,
                          ),
                          title: Text(job.title ?? job.url),
                          subtitle: Text(
                            '${job.status == 'processing' ? 'Processing' : 'Queued'} · ${job.url}',
                          ),
                        ),
                    if (!screenshots && continueNote != null)
                      AppTile(
                        key: Key(
                          '${screenshots ? 'screenshots' : 'articles'}-continue-reading',
                        ),
                        flat: true,
                        icon: AppIcons.read,
                        title: 'Continue reading · ${continueNote.title}',
                        meta: LinearProgressIndicator(value: continueProgress),
                        trailing: Text('${(continueProgress * 100).round()}%'),
                        onTap: () => widget.onReadPath(continueNote!.path),
                      ),
                    if (filtered.isEmpty &&
                        (screenshots || widget.articleJobs.isEmpty))
                      _emptyState(all),
                    for (final (header, notes) in groups) ...[
                      if (header.isNotEmpty)
                        AppSectionHeader(title: header, count: notes.length),
                      for (final (i, note) in notes.indexed) ...[
                        if (i > 0) const Divider(height: 1),
                        _row(note),
                      ],
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _emptyState(List<NoteRef> all) {
    final searching = !widget.searchReady && _query.text.trim().isNotEmpty;
    return AppEmptyState(
      icon: screenshots ? AppIcons.screenshot : Icons.article_outlined,
      loading: widget.indexing && all.isEmpty || searching,
      title: widget.indexing && all.isEmpty
          ? 'Indexing…'
          : searching
          ? 'Indexing search…'
          : all.isNotEmpty ||
                _query.text.trim().isNotEmpty ||
                statusFilter != null ||
                relevanceFilter != null ||
                categoryFilter != null
          ? 'Nothing matches'
          : screenshots
          ? 'No screenshots yet'
          : 'No articles yet',
      hint: all.isEmpty
          ? screenshots
                ? 'Import screenshots to get started.'
                : 'Import an article above to get started.'
          : 'Try another search or filter.',
    );
  }

  String _screenshotMetadata(NoteRef note) => [
    if (screenshotCapturedAt(note) case final time?) localTime(time),
    _source(note)?.trim() ?? '',
  ].where((part) => part.isNotEmpty).join(' · ');

  String _screenshotTitle(NoteRef note) {
    final title = note.title.trim();
    if (title.isNotEmpty &&
        !title.startsWith('Screenshot_') &&
        !RegExp(
          r'\.(png|jpe?g|webp|gif|heic|heif|bmp|tiff?)$',
          caseSensitive: false,
        ).hasMatch(title)) {
      return title;
    }
    final description = note.screenshotDescription.trim();
    if (description.isNotEmpty) {
      final sentence = description
          .replaceAll(RegExp(r'\s+'), ' ')
          .split(RegExp(r'(?<=[.!?。！？])\s+'))
          .first;
      return sentence.characters.length <= 60
          ? sentence
          : '${sentence.characters.take(59)}…';
    }
    return 'Screenshot';
  }

  void _screenshotActions(NoteRef note) => unawaited(
    showAppSheet<void>(
      context,
      builder: (context) => AppSheet(
        title: _screenshotTitle(note),
        children: [
          Wrap(
            spacing: kSpace12,
            children: [
              PropertySelectChip(
                value: _bucket(note),
                options: statuses,
                labels: labels,
                tooltip: 'Change status',
                onChanged: (next) {
                  Navigator.pop(context);
                  unawaited(widget.onSetReadStatus(note, next));
                },
              ),
              PropertySelectChip(
                value: note.properties['relevance'] as String?,
                options: relevanceOptions,
                labels: relevanceLabels,
                tooltip: 'Set relevance',
                placeholder: '★',
                onChanged: (next) {
                  Navigator.pop(context);
                  unawaited(widget.onSetRelevance(note, next));
                },
              ),
            ],
          ),
          ListTile(
            leading: const Icon(Icons.open_in_new),
            title: const Text('Open screenshot'),
            onTap: () {
              Navigator.pop(context);
              widget.onReadPath(note.path);
            },
          ),
          ListTile(
            leading: const Icon(AppIcons.delete),
            title: const Text('Delete screenshot…'),
            onTap: () {
              Navigator.pop(context);
              unawaited(widget.onDeleteArticle(note));
            },
          ),
        ],
      ),
    ),
  );

  Widget _screenshotCard(NoteRef note) {
    final title = _screenshotTitle(note);
    final category = _category(note);
    final showTitle =
        title.toLowerCase() != 'screenshot' &&
        !RegExp(
          r'^(screenshot|img|dsc|shot)[_-]',
          caseSensitive: false,
        ).hasMatch(title);
    return Card(
      key: ValueKey(note.path),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusMedium),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onReadPath(note.path),
        onLongPress: () => _screenshotActions(note),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ScreenshotThumbnail(
              note: note,
              imageResolver: widget.imageResolver,
              width: null,
              height: null,
            ),
            const Align(
              alignment: Alignment.bottomCenter,
              child: FractionallySizedBox(
                heightFactor: 0.35,
                widthFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, kImageGradientScrim],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showTitle)
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.titleSmall?.copyWith(color: kOnImage),
                    ),
                  Row(
                    children: [
                      if (category != null) ...[
                        Icon(
                          _categoryIcons[category] ?? Icons.category,
                          size: 14,
                          color: kOnImage,
                          semanticLabel: category,
                        ),
                        const SizedBox(width: kSpace4),
                      ],
                      Expanded(
                        child: Text(
                          _screenshotMetadata(note),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: kOnImage),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: PopupMenuButton<String>(
                tooltip: 'Screenshot actions',
                style: IconButton.styleFrom(
                  backgroundColor: kImageControlScrim,
                  foregroundColor: kOnImage,
                  minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                  padding: const EdgeInsets.all(kSpace4),
                  shape: const CircleBorder(),
                ),
                icon: const Icon(
                  AppIcons.overflow,
                  size: kIconSmall,
                  color: kOnImage,
                ),
                onSelected: (value) {
                  if (value == 'open') widget.onReadPath(note.path);
                  if (value == 'delete') {
                    unawaited(widget.onDeleteArticle(note));
                  }
                  if (value.startsWith('status:')) {
                    unawaited(
                      widget.onSetReadStatus(
                        note,
                        value.substring('status:'.length),
                      ),
                    );
                  }
                  if (value.startsWith('relevance:')) {
                    unawaited(
                      widget.onSetRelevance(
                        note,
                        value.substring('relevance:'.length),
                      ),
                    );
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'open',
                    child: Text('Open screenshot'),
                  ),
                  for (final status in statuses)
                    PopupMenuItem(
                      value: 'status:$status',
                      child: Text(labels[status]!),
                    ),
                  for (final relevance in relevanceOptions)
                    PopupMenuItem(
                      value: 'relevance:$relevance',
                      child: Text(relevanceLabels[relevance]!),
                    ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      'Delete screenshot…',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(NoteRef note) {
    final menuKey = GlobalKey<PopupMenuButtonState<String>>();
    final subtitle = [
      ?_source(note),
      if (note.tags.isNotEmpty) note.tags.map((tag) => '#$tag').join(' '),
    ].join(' · ');
    return ListTile(
      leading: screenshots
          ? ScreenshotThumbnail(note: note, imageResolver: widget.imageResolver)
          : const Icon(Icons.article_outlined),
      title: Text(note.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (subtitle.isNotEmpty)
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          _metadata(note),
        ],
      ),
      trailing: PopupMenuButton<String>(
        key: menuKey,
        tooltip: 'More',
        icon: const Icon(AppIcons.overflow, size: kIcon),
        onSelected: (value) {
          if (value == 'delete') unawaited(widget.onDeleteArticle(note));
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'delete',
            child: Text(
              screenshots ? 'Delete screenshot…' : 'Delete article',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
      onTap: () => widget.onReadPath(note.path),
      onLongPress: () => menuKey.currentState?.showButtonMenu(),
    );
  }

  Widget _metadata(NoteRef note) {
    final status = _bucket(note);
    final progress = widget.progressByPath[note.path] ?? 0;
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      'reading' => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      'read' => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      _ => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
    };
    return Wrap(
      spacing: kSpace8,
      runSpacing: kSpace4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (progress > 0 && progress < 1)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${(progress * 100).round()}%',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(width: kSpace4),
              SizedBox(
                width: 40,
                child: LinearProgressIndicator(value: progress),
              ),
            ],
          ),
        PropertySelectChip(
          value: status,
          options: statuses,
          labels: labels,
          tooltip: 'Change status',
          backgroundColor: background,
          foregroundColor: foreground,
          onChanged: (next) => unawaited(widget.onSetReadStatus(note, next)),
        ),
        PropertySelectChip(
          value: note.properties['relevance'] as String?,
          options: relevanceOptions,
          labels: relevanceLabels,
          tooltip: 'Set relevance',
          placeholder: '★',
          onChanged: (next) => unawaited(widget.onSetRelevance(note, next)),
        ),
      ],
    );
  }
}
