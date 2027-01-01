import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/github_client.dart';
import 'dart:async';
import 'dart:math' show max;
import 'package:anthorum_core/anthorum_core.dart' show VaultStorage, Board;
import 'boards_tab.dart';
import 'dart:typed_data';
import 'agenda_timeline.dart';
import 'article_list.dart';
import 'screenshot_list.dart';
import 'audio_shelf.dart' show ListHost;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'note_list.dart';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../index_views.dart';
import 'package:anthorum_core/models.dart';
import '../controlled_editor.dart' show localTime;
import '../article_jobs.dart';
import 'package:anthorum_ui/surfaces.dart' show Surface;
import 'package:anthorum_ui/table/list_shell.dart'
    show ListAction, ListActionsButton, ListHeading, listActionItems;
import 'calendar_tab.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/kind_menu.dart';
import 'package:anthorum_ui/date_format.dart';
import 'task_row.dart';
import '../task_agenda.dart';
import 'task_list.dart';
import 'today_dock.dart';
import 'today_sheet.dart';
export '../task_agenda.dart' show isTaskInTodayAgenda, isTaskOverdue;
export 'library_things.dart'
    show LibraryTitle, deletePageWithUndo, deleteThing, newThingPage;

class WorkSurface extends StatelessWidget {
  const WorkSurface({super.key, required this.child, this.gutter = true});

  final Widget child;

  /// Off for the Library: its lists reach the edges and bring their own gutter.
  final bool gutter;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: Padding(
      padding: gutter
          ? const EdgeInsets.fromLTRB(kSpace16, kSpace8, kSpace16, kSpace16)
          : EdgeInsets.zero,
      child: child,
    ),
  );
}

/// Continue-reading is for articles only: entities are often stored with
/// kind 'note' (created before their kind is rewritten), so allowing any
/// non-article kind lets them leak in.
bool continueReadingEligible(NoteRef note) => note.kind == 'article';

class TodayPage extends StatefulWidget {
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
    this.revision,
    this.indexing = false,
    this.typing = false,
    this.onIncoming,
    this.incomingCount = 0,
    this.questions = const AlwaysStoppedAnimation(0),
    this.referencesView,
    this.referenceCount = 0,
  });

  final bool indexing;

  /// The keyboard is up: the editor gets the screen (the caller reads the
  /// inset above the Scaffold, which consumes it for its body).
  final bool typing;
  final VoidCallback? onAllTasks;
  final Map<String, NoteRef> notes;

  /// Another value when [tasks] or [notes] changed in place.
  final Object? revision;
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

  /// Opens Incoming at this day.
  final VoidCallback? onIncoming;

  /// What of this day waits in Incoming, and what waits there in all. The
  /// second is counted later, so the larger one shows.
  final int incomingCount;
  final ValueListenable<int> questions;
  final Widget? referencesView;
  final int referenceCount;

  @override
  State<TodayPage> createState() => _TodayPageState();
}

typedef _DayPlan = ({
  List<TaskRef> agenda,
  List<TaskRef> overdue,
  List<CalendarItem> todayEvents,
  List<CalendarItem> upcoming,
});

class _TodayPageState extends State<TodayPage> {
  List<CalendarItem> get events => widget.events;
  DateTime? get shownDay => widget.shownDay;
  ValueChanged<DateTime>? get onOpenDay => widget.onOpenDay;
  List<TaskRef> get tasks => widget.tasks;
  List<(NoteRef note, double progress)> get recent => widget.recent;
  Widget get editor => widget.editor;
  ValueChanged<String> get onOpenPath => widget.onOpenPath;
  Future<void> Function(TaskRef task, String status) get onSetStatus =>
      widget.onSetStatus;
  Future<void> Function(TaskRef, String, String)? get onSetField =>
      widget.onSetField;
  ValueChanged<String>? get onReadPath => widget.onReadPath;
  VoidCallback? get onAllTasks => widget.onAllTasks;
  Map<String, NoteRef> get notes => widget.notes;
  bool get typing => widget.typing;
  int get incomingCount => widget.incomingCount;
  Widget? get referencesView => widget.referencesView;
  int get referenceCount => widget.referenceCount;

  /// What the open sheet draws, renewed by each build: the sheet is a route of
  /// its own, so without [_changes] a ticked task stayed there unticked.
  Map<TodaySection, WidgetBuilder> _sections = const {};
  final _changes = ValueNotifier(0);

  /// The day's tasks and events, sorted once per list of tasks and events.
  _DayPlan? _plan;
  Object? _planKey;

  _DayPlan _planOf(String today) {
    final key = (tasks, notes, widget.revision, events, today);
    if (_plan case final plan? when _planKey == key) return plan;
    _planKey = key;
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
    return _plan = (
      agenda: agenda,
      overdue: overdue,
      todayEvents: todayEvents,
      upcoming: upcoming,
    );
  }

  @override
  void didUpdateWidget(TodayPage old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _changes.value++;
    });
  }

  @override
  void dispose() {
    _changes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final today = isoDay(shownDay ?? DateTime.now());
    final (:agenda, :overdue, :todayEvents, :upcoming) = _planOf(today);
    final next = todayEvents.isEmpty ? upcoming.firstOrNull : null;
    final nextDay = DateTime.tryParse(next?.date ?? '');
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

    _sections = {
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
                // Surface: todayAgenda
                ListTile(
                  title: Text(
                    'Nothing today · Next: ${compactHumanDate(nextDay!, now: nextDay)} ${nextStart == null ? '' : '${localTime(nextStart)} '}${next.title}',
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
                  padding: const EdgeInsets.symmetric(horizontal: kSpace8),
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
                  children: [for (final task in overdue) taskRow(task)],
                ),
              if (onAllTasks != null)
                // Surface: libraryTasks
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
      if (referenceCount > 0) TodaySection.refs: (_) => referencesView!,
    };

    return Column(
      children: [
        Expanded(key: const ValueKey('today-editor'), child: editor),
        if (!typing)
          ValueListenableBuilder(
            valueListenable: widget.questions,
            builder: (context, questions, _) => TodayDock(
              incomingFirst: true,
              counts: {
                TodaySection.agenda: agendaCount,
                TodaySection.reading: recent.length,
                TodaySection.incoming: max(incomingCount, questions),
                TodaySection.refs: referenceCount,
              },
              agendaNext: agendaNext,
              onOpen: (section) => section == TodaySection.incoming
                  ? widget.onIncoming?.call()
                  : showTodaySheet(
                      context,
                      day: shownDay,
                      initial: section,
                      changes: _changes,
                      sections: () => _sections,
                    ),
            ),
          ),
      ],
    );
  }
}

/// The one add button of a Library page; none for a kind the app cannot add.
/// With [menu] the button is New and opens all of [adds] over itself, else it
/// does the first of them.
Widget? libraryAddButton(List<ListAction> adds, {bool menu = false}) =>
    adds.isEmpty
    ? null
    : Builder(
        builder: (context) => FloatingActionButton.extended(
          key: const ValueKey('library-new'),
          // Search pops back onto Library while the old button is still
          // animating out; two default hero tags collide.
          heroTag: null,
          onPressed: menu
              ? () => unawaited(_showAddMenu(context, adds))
              : adds.first.onSelected,
          icon: Icon(menu ? Icons.add : adds.first.icon),
          label: Text(menu ? 'New' : adds.first.label),
        ),
      );

Future<void> _showAddMenu(BuildContext button, List<ListAction> adds) async {
  final overlay =
      Navigator.of(button).overlay!.context.findRenderObject()! as RenderBox;
  final box = button.findRenderObject()! as RenderBox;
  final at = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  // A row with a line under its name is taller.
  final height =
      adds.length * kMinTapTarget +
      adds.where((add) => add.subtitle != null).length * kSpace24 +
      kSpace24;
  final chosen = await showMenu<ListAction>(
    context: button,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(at.left, at.top - height, at.width, 0),
      Offset.zero & overlay.size,
    ),
    items: listActionItems(button, adds),
  );
  chosen?.onSelected();
}

/// The other ways to add, for the end of the app bar.
Widget? libraryAddMenu(List<ListAction> adds) => adds.length < 2
    ? null
    : ListActionsButton(
        key: const ValueKey('library-more'),
        tooltip: 'More ways to add',
        icon: const Icon(AppIcons.overflowVertical),
        actions: () => adds.sublist(1),
      );

/// What a new item of the shown kind starts from: the lists write it while the
/// person looks around, the add button reads it when pressed.
class LibraryAddTarget {
  /// The kind of the chosen chip in Notes.
  String? noteKind;

  /// The trip or project chosen in Notes: a new page goes into it.
  NoteRef? thing;

  /// The day chosen in Calendar.
  DateTime day = DateTime.now();
}

/// One kind of thing at a time, named in the row under the app bar. The page
/// around it shows [adds] of the current kind: the first as the floating
/// button, the others in the app bar's menu.
class LibraryView extends StatelessWidget {
  const LibraryView({
    super.key,
    this.addTarget,
    this.onSaveLink,
    this.onImportScreenshots,
    this.onNewTask,
    this.onNewEvent,
    this.onRecordAudio,
    this.onImportAudio,
    required this.index,
    this.initialTab = Surface.libraryNotes,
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
    this.onCreateDocument,
    this.onImportBook,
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
    this.githubClient,
    this.onOpenColumns,
    this.onOpenKindTable,
    this.boardDeviceId = 'unknown',
    this.searchPaths,
    this.showArticles = true,
    this.onNewThing,
    this.onNewPageIn,
    this.onDeleteThing,
    this.onAddFile,
  });

  /// New > Trip or project.
  final VoidCallback? onNewThing;

  /// New page while a trip or project is chosen.
  final ValueChanged<NoteRef>? onNewPageIn;

  /// "Delete trip" on its row.
  final ValueChanged<NoteRef>? onDeleteThing;

  /// "Add a file or PDF" of the empty Library.
  final VoidCallback? onAddFile;

  /// Articles belong to the Research extension (CX.3). The numbers of the kinds
  /// in [initialTab] and [onTabChanged] stay the same with them hidden:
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

  final LibraryAddTarget? addTarget;
  final VoidCallback? onSaveLink;
  final VoidCallback? onImportScreenshots;
  final VoidCallback? onNewTask;
  final ValueChanged<DateTime>? onNewEvent;
  final VoidCallback? onRecordAudio;
  final VoidCallback? onImportAudio;
  final void Function(BuildContext, Board)? onOpenColumns;
  final ValueChanged<String>? onOpenKindTable;
  final String boardDeviceId;
  final Future<Uint8List?> Function(String)? imageResolver;
  final Surface initialTab;
  final ValueChanged<Surface>? onTabChanged;
  final VaultIndex? index;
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

  /// Null hides New document (it comes with the Research extension).
  final VoidCallback? onCreateDocument;

  /// "Book or PDF", in every vault: using it switches its extension on.
  final VoidCallback? onImportBook;
  final Future<void> Function() onImportMarkdownArticles;
  final ValueChanged<String> onReadPath;
  final Future<void> Function(NoteRef note) onDeleteArticle;

  /// Builds Audio; null (e.g. filtered sub-views) hides the kind.
  final Widget Function(List<NoteRef> notes, ListHost host)? audioShelf;

  /// The kinds shown, in order (see [showArticles]).
  List<KindChoice<Surface>> get _kinds => [
    for (final (surface, icon) in [
      (Surface.libraryNotes, Icons.description_outlined),
      if (showArticles) (Surface.libraryArticles, Icons.article_outlined),
      (Surface.libraryScreenshots, AppIcons.screenshot),
      (Surface.libraryTasks, Icons.checklist),
      (Surface.libraryCalendar, AppIcons.calendarDate),
      if (audioShelf != null) (Surface.libraryAudio, Icons.graphic_eq),
      if (boardStorage != null)
        (Surface.libraryBoards, Icons.dashboard_outlined),
    ])
      (
        value: surface,
        label: surface.label,
        icon: icon,
        key: ValueKey('library-kind-${surface.label}'),
      ),
  ];

  /// [tab], or Pages when that kind is hidden.
  Surface shownTab(Surface tab) =>
      _kinds.any((kind) => kind.value == tab) ? tab : Surface.libraryNotes;

  /// Notes makes three kinds of page, all behind one New button.
  bool addsInOneMenu(Surface tab) => shownTab(tab) == Surface.libraryNotes;

  /// The ways to add to the kind [tab]. Unless [addsInOneMenu], the first is the page's floating
  /// button, the others go in the app bar's menu.
  List<ListAction> adds(Surface tab) => switch (shownTab(tab)) {
    Surface.libraryNotes => [
      // Surface: createPage
      ListAction('New page', Icons.note_add_outlined, () {
        if ((addTarget?.thing, onNewPageIn) case (final thing?, final add?)) {
          add(thing);
        } else {
          onCreateNote(addTarget?.noteKind ?? 'note');
        }
      }),
      // Surface: createEntity
      ListAction(
        'New person or place',
        Icons.person_add_alt,
        onCreateEntity,
        subtitle: 'A page about them. To share with them, open More',
      ),
      if (onNewTask case final add?)
        // Surface: libraryTasks
        ListAction(
          'Task',
          Icons.check_box_outlined,
          add,
          subtitle: 'Something to do that you can tick off',
        ),
      if (onNewThing case final add?)
        // Surface: createPage
        ListAction('Trip or project', Icons.luggage_outlined, add),
      if (onCreateDocument case final create?)
        // Surface: createDocument
        ListAction('New document', Icons.description_outlined, create),
      if (onImportBook case final import?)
        ListAction(
          Surface.createBook.label,
          AppIcons.books,
          import,
          subtitle: 'Read it, keep it, or copy its text to pages',
        ),
    ],
    Surface.libraryArticles => [
      if (onSaveLink case final save?)
        // Surface: libraryArticles
        ListAction('Save link', Icons.add_link, save),
      // Surface: libraryArticles
      ListAction(
        'Import Markdown articles',
        Icons.file_upload_outlined,
        () => unawaited(onImportMarkdownArticles()),
      ),
    ],
    Surface.libraryScreenshots => [
      if (onImportScreenshots case final import?)
        // Surface: libraryScreenshots
        ListAction('Import', AppIcons.photoImport, import),
    ],
    Surface.libraryTasks => [
      // Surface: libraryTasks
      if (onNewTask case final add?) ListAction('New task', Icons.add, add),
    ],
    Surface.libraryCalendar => [
      if (onNewEvent case final add?)
        // Surface: libraryCalendar
        ListAction(
          'New event',
          Icons.add,
          () => add(addTarget?.day ?? DateTime.now()),
        ),
    ],
    Surface.libraryAudio => [
      if (onRecordAudio case final record?)
        // Surface: libraryAudio
        ListAction('Record', Icons.mic, record),
      if (onImportAudio case final import?)
        // Surface: libraryAudio
        ListAction('Import file', Icons.audio_file_outlined, import),
    ],
    _ => [
      // Surface: libraryBoards
      ListAction(
        'New whiteboard',
        Icons.add,
        () => boardsController?.newWhiteboard?.call(),
      ),
      if (githubClient != null)
        // Surface: boardGitHub
        ListAction(
          'New GitHub project board',
          Icons.dashboard_customize_outlined,
          () => boardsController?.newProjectBoard?.call(),
        ),
    ],
  };

  /// Whether the vault has something of [tab]: those kinds stand in the row,
  /// the others under More.
  bool _has(Surface tab) => switch (tab) {
    Surface.libraryArticles =>
      articleJobs.isNotEmpty || _ofKind('article').isNotEmpty,
    Surface.libraryScreenshots => _ofKind('screenshot').isNotEmpty,
    Surface.libraryAudio => _ofKind('audio').isNotEmpty,
    Surface.libraryBoards => false,
    _ => true,
  };

  @override
  Widget build(BuildContext context) => _KindPages(
    kinds: _kinds,
    has: _has,
    boards: boardStorage,
    initial: shownTab(initialTab),
    onChanged: onTabChanged,
    page: _page,
  );

  List<NoteRef> _ofKind(String kind) =>
      index?.notesOfKindView(kind) ?? const <NoteRef>[];

  Widget _page(Surface tab) => switch (tab) {
    Surface.libraryNotes => NoteList(
      searchOpen: searchOpen,
      // Without Articles, articles list under Notes instead (persona journey
      // J-003).
      listArticles: !showArticles,
      listAudio: audioShelf == null,
      storage: boardStorage,
      imageResolver: imageResolver,
      searchPaths: searchPaths,
      searchRevision: searchRevision,
      index: index,
      favoriteIds: favoriteIds,
      recentPaths: recentPaths,
      indexing: indexing,
      // An article listed here opens to read, as from Articles: text size and
      // reading settings (persona role round 2026-12-16, mama_03).
      onOpenPath: (path) => index?.notesByPath[path]?.kind == 'article'
          ? onReadPath(path)
          : onOpenPath(path),
      onKindChip: (kind) => addTarget?.noteKind = kind,
      // Kept there, so that the Library opens on the same trip again.
      thing: addTarget?.thing?.id,
      onThingChip: (thing) => addTarget?.thing = thing,
      onDeleteThing: onDeleteThing,
      emptyActions: [
        // Surface: createPage
        ListAction(
          'New page',
          Icons.note_add_outlined,
          () => onCreateNote('note'),
        ),
        if (onAddFile case final add?)
          // Surface: createBook
          ListAction('Add a file or PDF', Icons.attach_file, add),
        // Surface: createEntity
        ListAction('Add a person', Icons.person_add_alt, onCreateEntity),
      ],
      shelfPrefs: shelfPrefs,
      onShelfPrefsChanged: onShelfPrefsChanged,
      onOpenKindTable: onOpenKindTable,
      searchReady: searchReady,
    ),
    Surface.libraryArticles => ArticleList(
      notes: _ofKind('article'),
      notesByPath: index?.notesByPath ?? const <String, NoteRef>{},
      jobs: articleJobs,
      progressByPath: progressByPath,
      noteToCluster: noteToCluster,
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
    Surface.libraryScreenshots => ScreenshotList(
      notes: _ofKind('screenshot'),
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
    Surface.libraryTasks => TaskList(
      tasks: index?.tasks ?? const <TaskRef>[],
      notes: index?.notesByPath ?? const <String, NoteRef>{},
      revision: index == null ? null : (index, index!.viewsRevision),
      indexing: indexing,
      onOpenPath: onOpenPath,
      onSetStatus: onSetTaskStatus,
      onSetField: onSetTaskField,
      onNewTask: onNewTask,
      imageResolver: imageResolver,
      storage: boardStorage,
      prefs: shelfPrefs,
      onPrefsChanged: onShelfPrefsChanged,
      searchOpen: searchOpen,
    ),
    Surface.libraryCalendar => CalendarTab(
      onSetStatus: onSetTaskStatus,
      onSetField: onSetTaskField,
      imageResolver: imageResolver,
      index: index,
      calendar: calendar,
      dayMarks: dayMarks,
      indexing: indexing,
      onOpenPath: onOpenPath,
      onOpenDay: onOpenDay,
      onDaySelected: (day) => addTarget?.day = day,
    ),
    Surface.libraryAudio => audioShelf!(_ofKind('audio'), (
      storage: boardStorage,
      prefs: shelfPrefs,
      onPrefsChanged: onShelfPrefsChanged,
      searchOpen: searchOpen,
      searchReady: searchReady,
      searchRevision: searchRevision,
      loading: indexing,
    )),
    _ => BoardsTab(
      storage: boardStorage!,
      githubClient: githubClient,
      onOpenColumns: onOpenColumns,
      deviceId: boardDeviceId,
      index: index,
      onOpenPath: onOpenPath,
      imageResolver: imageResolver,
      controller: boardsController,
      prefs: shelfPrefs,
      onPrefs: onShelfPrefsChanged,
    ),
  };
}

/// Keeps the chosen kind of a [LibraryView]. A new [initial] moves it, as Back
/// does in the app.
class _KindPages extends StatefulWidget {
  const _KindPages({
    required this.kinds,
    required this.has,
    required this.boards,
    required this.initial,
    required this.onChanged,
    required this.page,
  });

  final List<KindChoice<Surface>> kinds;
  final bool Function(Surface tab) has;
  final VaultStorage? boards;
  final Surface initial;
  final ValueChanged<Surface>? onChanged;
  final Widget Function(Surface tab) page;

  @override
  State<_KindPages> createState() => _KindPagesState();
}

class _KindPagesState extends State<_KindPages> {
  late Surface _tab = widget.initial;

  /// Keeps an open menu open when the row moves in the tree: the first notes
  /// arrive, or another kind has a list of another make.
  final _menu = GlobalKey();

  /// The vault has a board of its own.
  var _hasBoards = false;

  @override
  void initState() {
    super.initState();
    unawaited(_lookForBoards());
  }

  Future<void> _lookForBoards() async {
    final storage = widget.boards;
    if (storage == null) return;
    var found = false;
    try {
      found =
          await storage.exists('boards') &&
          (await storage.list(
            path: 'boards',
          )).any((entry) => entry.path.endsWith('.board.json'));
    } on Object catch (error, stack) {
      // Boards stays under More, where it says what is wrong.
      AppLog.instance?.record('look for boards', error, stack);
    }
    if (mounted && found != _hasBoards) setState(() => _hasBoards = found);
  }

  /// Pages, Tasks and Calendar first, then what the vault has; the chosen kind
  /// is always among them.
  bool _inRow(Surface tab) =>
      tab == _tab ||
      (tab == Surface.libraryBoards ? _hasBoards : widget.has(tab));

  int _order(Surface tab) => switch (tab) {
    Surface.libraryNotes => 0,
    Surface.libraryTasks => 1,
    Surface.libraryCalendar => 2,
    _ => 3,
  };

  @override
  void didUpdateWidget(_KindPages old) {
    super.didUpdateWidget(old);
    if (widget.boards != old.boards) unawaited(_lookForBoards());
    if (widget.initial != old.initial ||
        !widget.kinds.any((kind) => kind.value == _tab)) {
      _tab = widget.initial;
    }
  }

  void _choose(Surface tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    widget.onChanged?.call(tab);
  }

  @override
  Widget build(BuildContext context) {
    final menu = KindBar<Surface>(
      key: _menu,
      kinds: [
        for (var place = 0; place < 4; place++)
          for (final kind in widget.kinds)
            if (_order(kind.value) == place && _inRow(kind.value)) kind,
      ],
      more: [
        for (final kind in widget.kinds)
          if (!_inRow(kind.value)) kind,
      ],
      selected: _tab,
      onSelected: _choose,
    );
    final page = widget.page(_tab);
    // Calendar and Boards are no lists with buttons of their own.
    if (_tab == Surface.libraryCalendar || _tab == Surface.libraryBoards) {
      return Column(
        children: [
          KindRow(menu: menu),
          Expanded(child: page),
        ],
      );
    }
    return ListHeading(menu: menu, child: page);
  }
}
