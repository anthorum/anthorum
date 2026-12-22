import '../github/github_client.dart';
import 'dart:async';
import 'package:anthorum_core/anthorum_core.dart' show VaultStorage, Board;
import 'whiteboard.dart';
import 'dart:typed_data';
import 'agenda_timeline.dart';
import 'article_list.dart';
import 'screenshot_list.dart';
import 'audio_shelf.dart' show ListHost;
import 'app_icons.dart';
import 'note_list.dart';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../controlled_editor.dart' show localTime;
import '../article_jobs.dart';
import 'calendar_tab.dart';
import 'constants.dart';
import 'ds/edge_fade.dart';
import 'date_format.dart';
import 'task_row.dart';
import 'task_agenda.dart';
import 'task_list.dart';
import 'today_dock.dart';
import 'today_sheet.dart';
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
    final ordered = tasksInAgendaOrder(tasks, notes);
    List<TaskRef> when(String value) => [
      for (final task in ordered)
        if (taskWhen(task, notes, today) == value) task,
    ];
    final agenda = when('Today');
    final overdue = when('Overdue');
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
  final Widget Function(List<NoteRef> notes, ListHost host)? audioShelf;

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
                    NoteList(
                      searchOpen: searchOpen,
                      // No Articles tab: articles list under Notes instead
                      // (persona journey J-003).
                      listArticles: !showArticles,
                      listAudio: audioShelf == null,
                      storage: boardStorage,
                      imageResolver: imageResolver,
                      searchPaths: searchPaths,
                      searchRevision: searchRevision,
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
                      ArticleList(
                        notes: pagedNotes ?? index?.notes ?? const <NoteRef>[],
                        notesByPath:
                            index?.notesByPath ?? const <String, NoteRef>{},
                        jobs: articleJobs,
                        progressByPath: progressByPath,
                        noteToCluster: noteToCluster,
                        imageResolver: imageResolver,
                        onReadPath: onReadPath,
                        onSetReadStatus: onSetReadStatus,
                        onSetRelevance: onSetRelevance,
                        onDelete: onDeleteArticle,
                        onImport: onImportMarkdownArticles,
                        loading: indexing,
                        storage: boardStorage,
                        prefs: shelfPrefs,
                        onPrefsChanged: onShelfPrefsChanged,
                        searchOpen: searchOpen,
                        searchPaths: searchPaths,
                        searchReady: searchReady,
                        searchRevision: searchRevision,
                      ),
                    ScreenshotList(
                      notes: pagedNotes ?? index?.notes ?? const <NoteRef>[],
                      imageResolver: imageResolver,
                      onReadPath: onReadPath,
                      onSetReadStatus: onSetReadStatus,
                      onSetRelevance: onSetRelevance,
                      onDelete: onDeleteArticle,
                      loading: indexing,
                      storage: boardStorage,
                      prefs: shelfPrefs,
                      onPrefsChanged: onShelfPrefsChanged,
                      searchOpen: searchOpen,
                      searchPaths: searchPaths,
                      searchReady: searchReady,
                      searchRevision: searchRevision,
                    ),
                    TaskList(
                      tasks: index?.tasks ?? const <TaskRef>[],
                      notes: index?.notesByPath ?? const <String, NoteRef>{},
                      indexing: indexing,
                      onOpenPath: onOpenPath,
                      onSetStatus: onSetTaskStatus,
                      onSetField: onSetTaskField,
                      imageResolver: imageResolver,
                      storage: boardStorage,
                      prefs: shelfPrefs,
                      onPrefsChanged: onShelfPrefsChanged,
                      searchOpen: searchOpen,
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
                      audioShelf!(
                        pagedNotes ?? index?.notes ?? const <NoteRef>[],
                        (
                          storage: boardStorage,
                          prefs: shelfPrefs,
                          onPrefsChanged: onShelfPrefsChanged,
                          searchOpen: searchOpen,
                          searchReady: searchReady,
                          searchRevision: searchRevision,
                          loading: indexing,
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
