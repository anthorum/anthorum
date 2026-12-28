part of '../app_mobile.dart';

// Library's add button reaches the Boards list. A part can't add State fields.
final _boardsController = BoardsTabController();

/// The hint in today's empty page on the Journal.
const _journalHint = 'Write something…';

/// What open Details leave for the text of the page under them.
const _kPageTextRoom = 120.0;

// Widgets cut out of _HomeScreenState.build (W63.13); context is the State's.
extension _HomePanes on _HomeScreenState {
  /// Same index as global Search, so a tab finds what Search finds.
  Future<Set<String>> _searchPaths(String query) async {
    final opened = vault;
    try {
      return {
        for (final r in await workspace.searchNotes(query, limit: 1000)) r.path,
      };
    } catch (error, stack) {
      if (mounted && identical(vault, opened)) {
        showError(
          ScaffoldMessenger.of(context),
          'search the text of the pages',
          error,
          stack: stack,
        );
      }
      rethrow;
    }
  }

  void _keepShelfPrefs(Map<String, String> prefs) {
    final registry = vaultRegistry;
    if (registry == null) return;
    // Merge against the live map: a shelf sends only its own keys.
    unawaited(registry.updateShelfPrefs({...registry.shelfPrefs, ...prefs}));
    // A tab built again later reads them from here.
    _redraw();
  }

  LibraryView _libraryPane(Vault? v, CommunityMap? communities) => LibraryView(
    // Another vault starts without this one's search and filters.
    key: ValueKey(('library', vaultRegistry?.activeId)),
    addTarget: _libraryAddTarget,
    onSaveLink: () => unawaited(_libraryAdd.saveLink()),
    onImportScreenshots: () => unawaited(_libraryAdd.importScreenshots()),
    onNewTask: () => unawaited(_libraryAdd.newTask()),
    onNewEvent: (day) => unawaited(_libraryAdd.newEvent(day)),
    onRecordAudio: () => unawaited(_audio.recordAudioNote()),
    onImportAudio: () => unawaited(_audio.importAudioNote()),
    searchPaths: _searchPaths,
    searchReady: workspace.searchReady,
    searchRevision: workspace.searchRevision,
    favoriteIds: _favoriteIds,
    recentPaths: _reading.recentPaths(),
    boardStorage: v?.markedStorage,
    boardsController: _boardsController,
    githubClient: workspace.githubTools ? workspace.githubClient : null,
    boardDeviceId: vaultRegistry?.deviceId ?? 'unknown',
    onOpenColumns: _openBoardScreen,
    showArticles: workspace.shows(Surface.libraryArticles),
    initialTab: _libraryTab,
    // The add button and the app bar's menu follow the kind.
    onTabChanged: (tab) => _rebuild(() => _libraryTab = tab),
    articleJobs: _articleJobs,
    index: index,
    calendar: workspace.calendar,
    dayMarks: workspace.calendarDayMarks,
    indexing: _awaitingNotes,
    // Insertion order stays newest-opened-first — the shelf's
    // continue-reading card takes the first in-progress entry.
    progressByPath: {
      for (final r in _reading.mergedRecent()) r.path: r.progress,
    },
    onOpenPath: (path) {
      primaryDestination = 2;
      unawaited(_openPath(path));
    },
    onOpenDay: (day) {
      primaryDestination = 2;
      unawaited(_openDay(day));
    },
    onSetTaskStatus: _setTaskStatus,
    onSetTaskField: _setTaskField,
    imageResolver: _readAsset,
    onSetReadStatus: _setReadStatus,
    onSetRelevance: _setRelevance,
    noteToCluster: communities?.noteToCluster ?? const {},
    shelfPrefs: vaultRegistry?.shelfPrefs ?? const {},
    onShelfPrefsChanged: _keepShelfPrefs,
    audioShelf: _audio.audioShelf,
    onCreateNote: (kind) => unawaited(_newPage(kind: kind)),
    onCreateEntity: () =>
        unawaited(guarded(context, 'make the page', _magic.createEntity)),
    onCreateDocument: workspace.shows(Surface.createDocument)
        ? () => unawaited(_documents.newDocument())
        : null,
    onImportBook: () => unawaited(_bookImport.importBookFile()),
    onOpenKindTable: (kind) => unawaited(_openEntityKindTable(kind)),
    onNewThing: () => unawaited(_newInLibrary()),
    onNewPageIn: (thing) => unawaited(_newInLibrary(within: thing)),
    onDeleteThing: (thing) => unawaited(_deleteThing(thing)),
    onAddFile: () =>
        unawaited(guarded(context, 'add the file', _bookImport.importBookFile)),
    onImportMarkdownArticles: _markdownImport.importMarkdownArticles,
    onReadPath: _reading.readPath,
    onDeleteArticle: _reading.deleteArticle,
  );

  /// The open vault's or space's name, as every question of the Library says it.
  String get _placeName => vaultRegistry?.active.name ?? 'My notes';

  /// The other places, Share and Delete, under the Library's title.
  List<ListAction> _placeActions() {
    final registry = vaultRegistry;
    if (registry == null) return const [];
    final active = registry.active;
    return [
      for (final entry in registry.entries)
        ListAction(entry.name, AppIcons.folder, () {
          if (entry.id != registry.activeId) {
            unawaited(_vaults.switchVault(entry));
          }
        }, selected: entry.id == registry.activeId),
      // Surface: moreVaults
      ListAction(
        'Share',
        Icons.person_add_alt,
        () => unawaited(guarded(context, 'share', _sharePlace)),
      ),
      if (_vaults.groupVault)
        // Surface: moreVaults
        ListAction(
          'People and devices',
          Icons.people_outline,
          () => unawaited(
            guarded(context, 'show who is in it', _group.showPeople),
          ),
        ),
      // Surface: moreVaults
      ListAction(
        'Delete "${active.name}"…',
        AppIcons.delete,
        () => unawaited(_vaults.deleteVault(active)),
        destructive: true,
      ),
      // Surface: moreVaults
      ListAction('New or open another', Icons.add, _showVaults),
    ];
  }

  Future<void> _sharePlace() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    await openShareWithSomeone(
      context,
      registry: registry,
      showSharePage: () => _p2p.showDevices(),
      switchVault: _vaults.switchVault,
      newSharedVault: _group.newGroupSpace,
    );
  }

  /// More: Graph and Your year join once they have something to show (NU.10).
  List<MoreRow?> _moreRows() {
    MoreRow row(
      IconData icon,
      String title,
      VoidCallback open, {
      String? subtitle,
    }) => (icon: icon, title: title, subtitle: subtitle, open: open);
    MoreRow act(
      IconData icon,
      String title,
      _ShellAction action, {
      String? subtitle,
    }) => row(
      icon,
      title,
      () => unawaited(_runShellAction(action)),
      subtitle: subtitle,
    );
    final extensions = [
      if (vault != null)
        for (final entry in _extensions.expand((e) => e.more)) entry,
    ]..sort((a, b) => a.surface.index.compareTo(b.surface.index));
    final shown = [
      // Surface: moreGraph
      if (showsGraph(index)) act(AppIcons.graph, 'Graph', _ShellAction.graph),
      if (vault != null && workspace.shows(Surface.moreReview))
        // Surface: moreReview
        act(Icons.rate_review_outlined, 'Review', _ShellAction.review),
      if (vault != null && workspace.shows(Surface.moreProcessing))
        // Surface: moreProcessing
        act(Icons.hourglass_top, 'Processing', _ShellAction.processing),
      for (final entry in extensions)
        row(
          entry.icon,
          entry.surface.label,
          () => vault == null ? null : unawaited(entry.open(_host)),
        ),
      if (vault != null && showsYearRecap(entryDay()))
        // Surface: moreYear
        act(Icons.auto_awesome_outlined, 'Your year', _ShellAction.yearRecap),
    ];
    return [
      // Surface: moreShare
      act(Icons.person_add_alt, 'Share with someone', _ShellAction.share),
      // Surface: moreHelp
      act(
        Icons.help_outline,
        'Help',
        _ShellAction.help,
        subtitle: 'How do I… and where everything is',
      ),
      if (shown.isNotEmpty) ...[null, ...shown],
      null,
      // Surface: moreVaults
      act(AppIcons.folder, 'Vaults', _ShellAction.vaults),
      // Surface: moreSettings
      act(AppIcons.settings, 'Settings', _ShellAction.settings),
    ];
  }

  Future<void> _newInLibrary({NoteRef? within}) => newThingPage(
    context,
    workspace,
    within: within,
    open: (path) {
      primaryDestination = 2;
      unawaited(_openPath(path));
    },
  );

  Future<void> _deleteThing(NoteRef thing) async {
    if (dirty && !await _save()) return;
    if (!mounted) return;
    await deleteThing(
      context,
      workspace,
      thing,
      place: _placeName,
      device: vaultRegistry?.deviceId ?? 'unknown',
      leave: (doomed) async {
        _backViews.removeWhere((view) => doomed.contains(view.note));
        if (!doomed.contains(note)) return true;
        if (!await _openToday()) return false;
        // Stay here, where Undo shows it again.
        await _selectDestination(kLibraryPlace);
        return true;
      },
    );
  }

  /// Opens a page out of [board]. Back shows the board again, over the place
  /// it was opened from.
  Future<void> _openFromBoard(Board board, String path) async {
    final from = note;
    final before = _backViews.length;
    await _openPath(path);
    // A recording opens as a screen of its own: nothing to come back from.
    if (!mounted || note != path) return;
    // Over an open page nothing was kept: the page itself is the place.
    final overPage = _backViews.length <= before;
    if (overPage) _rememberView();
    final place = _backViews.removeLast();
    _backViews.add((
      mode: place.mode,
      destination: place.destination,
      libraryTab: place.libraryTab,
      knowledge: place.knowledge,
      searchQuery: place.searchQuery,
      board: board,
      note: overPage ? from : place.note,
      table: place.table,
    ));
    // The app bar's arrow follows the places kept.
    _redraw();
  }

  void _openBoardScreen(BuildContext context, Board board) {
    final v = vault;
    if (v == null) return;
    if (board.scopeExtra['github_project'] is Map) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GitHubProjectBoard(
            board: board,
            storage: v.storage,
            client: workspace.githubClient,
            deviceId: vaultRegistry?.deviceId ?? 'unknown',
          ),
        ),
      );
      return;
    }
    final boardIndex =
        index ?? const VaultIndex(notesByPath: {}, backlinksByTarget: {});
    // The person's board would copy the tree once into a file of its own and
    // then keep showing that copy, whatever changes in the family.
    if (board.id.startsWith('family-') && isFamilyBoard(board)) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Whiteboard(
            board: board,
            storage: v.markedStorage,
            index: boardIndex,
            deviceId: vaultRegistry?.deviceId ?? 'unknown',
            imageResolver: _readAsset,
            onOpenPath: (path) => unawaited(_openFromBoard(board, path)),
            onAddPicture: _addPersonPicture,
            prefs: vaultRegistry?.shelfPrefs ?? const {},
            onPrefs: _keepShelfPrefs,
          ),
        ),
      );
      return;
    }
    final entityId = board.scopeEntity ?? board.id;
    final entity =
        boardIndex.notes.where((note) => note.id == entityId).firstOrNull ??
        NoteRef(
          id: entityId,
          path: '',
          title: board.title,
          outgoingLinks: const [],
        );
    Navigator.of(context).push(
      // Surface: entityBoard
      MaterialPageRoute<void>(
        builder: (_) => _unifiedBoard(
          entity,
          v,
          boardIndex,
          sourceBoardId: board.id,
          openedFrom: board,
        ),
      ),
    );
  }

  /// The board of [entity], or the one saved as [openedFrom].
  Widget _unifiedBoard(
    NoteRef entity,
    Vault v,
    VaultIndex boardIndex, {
    String? sourceBoardId,
    Board? openedFrom,
  }) {
    final board =
        openedFrom ??
        Board(id: entity.id, title: entity.title, scopeEntity: entity.id);
    return UnifiedBoard(
      savedView: vaultRegistry?.shelfPrefs[boardViewPref(entity.id)],
      onViewChanged: (view) => _saveBoardView(entity.id, view),
      onTaskAdded: _reading.logBoardTask,
      entity: entity,
      sourceBoardId: sourceBoardId,
      deviceId: vaultRegistry?.deviceId ?? 'unknown',
      imageResolver: _readAsset,
      onAddPicture: _addPersonPicture,
      prefs: vaultRegistry?.shelfPrefs ?? const {},
      onPrefs: _keepShelfPrefs,
      onOpenPath: (path) => unawaited(_openFromBoard(board, path)),
      onOpenRepoFiles: _repoMap?.openTaskFiles,
      vault: v,
      index: boardIndex,
      setStatus: _setTaskStatus,
      mutateNote: workspace.mutateNote,
      addToNote: workspace.addToNote,
      githubClient: workspace.githubClient,
      githubTools: workspace.githubTools,
      onOpenUrl: _openUrl,
      refreshIndex: () async {
        await workspace.waitForMutationRefresh();
        return index;
      },
    );
  }

  void _saveBoardView(String id, String view) {
    final registry = vaultRegistry;
    if (registry == null) return;
    unawaited(
      registry.updateShelfPrefs({
        ...registry.shelfPrefs,
        boardViewPref(id): view,
      }),
    );
  }

  Widget _ideaHubStrip(DateTime day) => IdeaHubStrip(
    key: ValueKey((vault, workspace.indexRevision, isoDay(day))),
    index: index,
    day: isoDay(day),
    readSource: (path) => vault!.storage.readText(path),
    onOpenPath: _openPath,
  );

  Widget _captureButton() => IconButton(
    tooltip: 'Add a line with the time',
    icon: const Icon(Icons.more_time),
    onPressed: () => unawaited(_captureTimestamp()),
  );

  /// Whether Undo or Redo of the long-note editor stands in a phone's bar.
  bool get _historyInBar {
    final editor = _plainEditorKey.currentState;
    return mode == 'normal' &&
        _usePlainLongEditor &&
        (editor?.canUndo == true || editor?.canRedo == true);
  }

  /// Undo and redo of the long-note editor, which has no dock of its own.
  /// [whenUsable] shows one at a time, only while it can do something: with
  /// both usable Redo is in the page's ⋮ menu, so the title keeps its room.
  Widget _plainHistoryButtons({bool whenUsable = false}) => ListenableBuilder(
    listenable: _plainHistoryRevision,
    builder: (context, _) {
      final editor = _plainEditorKey.currentState;
      final canUndo = editor?.canUndo == true;
      final canRedo = editor?.canRedo == true;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canUndo || !whenUsable)
            IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo),
              onPressed: canUndo ? editor!.undo : null,
            ),
          if (!whenUsable || (canRedo && !canUndo))
            IconButton(
              tooltip: 'Redo',
              icon: const Icon(Icons.redo),
              onPressed: canRedo ? editor!.redo : null,
            ),
        ],
      );
    },
  );

  /// What the Journal shows over today's text: which day it is (swipe it for
  /// the day before or after) and the button for a line with the time.
  Widget _journalAbove(DateTime day, {required bool ideaHub}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _swipeDay(
        ValueListenableBuilder<bool>(
          valueListenable: workspace.dirtyNotifier,
          builder: (context, dirty, _) => JournalHeading(
            day: day,
            dirty: dirty,
            actions: [
              if (_usePlainLongEditor) _plainHistoryButtons(),
              _captureButton(),
            ],
          ),
        ),
      ),
      if (ideaHub) _ideaHubStrip(day),
    ],
  );

  /// The older days under today's text.
  List<Widget> _journalBelow(Vault v, DateTime day) => [
    const SliverToBoxAdapter(child: Divider(height: 1)),
    JournalFeed(
      before: day,
      onHelp: () => unawaited(_do.help()),
      processingJobs: _processingJobs,
      onSetStatus: _setTaskStatus,
      onSetField: _setTaskField,
      events: journalEvents(index, workspace.calendar),
      vault: v,
      index: index,
      indexRevision: workspace.indexRevision,
      resolveKind: _resolveKind,
      onAtomTap: (source) =>
          unawaited(_handleAtomSource(source, allowEdit: false)),
      onOpenPath: (path) => unawaited(_openPath(path)),
    ),
  ];

  Widget _richEditorPane(
    Vault? v,
    String? current,
    DateTime? currentDaily, {
    Widget? above,
    List<Widget>? below,
  }) => AnthorumRichEditor(
    hintText: below == null ? 'Start writing…' : _journalHint,
    pageScroll: below == null ? null : _journalScroll,
    above: above,
    below: below,
    processingJobs: _processingJobs,
    notePath: current,
    boardStorage: v?.markedStorage,
    issueAction:
        primaryDestination == 0 &&
            currentDaily != null &&
            v != null &&
            index != null &&
            !workspace.noteIsExtension
        ? (line) {
            final issue = index!.issues
                .where(
                  (i) =>
                      i.notePath == current &&
                      i.line == line &&
                      i.githubNumber == null,
                )
                .firstOrNull;
            if (issue == null) return null;
            final repo = issueGithubRepo(issue, index!);
            if (repo == null) return null;
            return () async {
              try {
                await sendIssueToGithub(
                  issue: issue,
                  repo: repo,
                  vault: v,
                  githubClient: workspace.githubClient,
                  mutateNote: workspace.mutateNote,
                );
                await workspace.waitForMutationRefresh();
              } catch (error, stack) {
                _failed('send the issue to GitHub', error, stack);
              }
            };
          }
        : null,
    closeIssueAction:
        primaryDestination == 0 &&
            currentDaily != null &&
            v != null &&
            index != null &&
            !workspace.noteIsExtension
        ? (line) {
            final issue = index!.issues
                .where(
                  (i) =>
                      i.notePath == current &&
                      i.line == line &&
                      i.githubNumber != null &&
                      i.status == 'done',
                )
                .firstOrNull;
            if (issue == null) return null;
            final repo = issueGithubRepo(issue, index!);
            if (repo == null) return null;
            return () async {
              try {
                final result = await closeIssueOnGithub(
                  issue: issue,
                  repo: repo,
                  githubClient: workspace.githubClient,
                );
                if (mounted) showSnack(context, result);
              } catch (error, stack) {
                _failed('close the issue on GitHub', error, stack);
              }
            };
          }
        : null,
    readOnly: workspace.noteIsExtension,
    popupBottomY: () {
      // Only pills docked at the bottom limit the popup. While the
      // keyboard is up the pills sit at the top (see `typing`), and
      // counting them squeezed the suggestions into a strip there.
      final bounds = [_statusPillBounds, _taskClockBounds]
          .where((key) => key.currentContext != null)
          .where(
            (key) =>
                (key.currentContext!.findRenderObject()! as RenderBox)
                    .localToGlobal(Offset.zero)
                    .dy >
                MediaQuery.sizeOf(key.currentContext!).height / 2,
          )
          .map(
            (key) => (key.currentContext!.findRenderObject()! as RenderBox)
                .localToGlobal(Offset.zero)
                .dy,
          );
      if (bounds.isEmpty) return null;
      return bounds.reduce((a, b) => a < b ? a : b);
    },
    focusNode: _captureFocus,
    controller: richController,
    revealQuery: _searchRevealQuery,
    revealOffset: _searchRevealOffset,
    revealGeneration: _searchRevealGeneration,
    onInsert: _addToNote.showMagicMenu,
    onMakeTask: () => _magic.runMagic(MagicAction.task),
    onApplyMagic: _magic.applyMagic,
    onSelectMention: (item) async {
      final event = workspace.feedEvents
          .where((e) => e.id == item.id)
          .firstOrNull;
      if (event != null) {
        await workspace.materializeEvent(event.path);
        unawaited(workspace.refreshIndex(always: true));
      }
    },
    onMentionQuery: (query, kind) async {
      // Query the note index (populated the moment the vault opens), not
      // the full-text search index — the latter can take a while to finish
      // building on large SAF vaults, and mentions must resolve instantly.
      // `[[Page#part`: the sections and marked passages of that page.
      if (kind == AutocompleteTriggerKind.wikiLink) {
        if (wikiLinkPart(query) case final part?) {
          final rows = <MentionSuggestion>[];
          for (final n in pagesForPart(
            index?.notesByPath.values ?? <NoteRef>[],
            part.page,
          )) {
            final source =
                await vault?.storage.readText(n.path).catchError((_) => '') ??
                '';
            rows.addAll(partSuggestions(n, pageParts(source), part.part));
          }
          return rows;
        }
      }
      final q = foldAccents(query.trim());
      final eventSuggestions = [
        for (final e in searchFeedEvents(
          workspace.feedEvents,
          query,
          today: DateTime.now(),
          editedDay:
              index?.notesByPath[current]?.date ??
              (_dailyDateOf(current) == null
                  ? null
                  : isoDay(_dailyDateOf(current)!)),
        ))
          MentionSuggestion(
            id: e.id,
            title: e.title,
            noteKind: 'event',
            subtitle: '${e.date} · ${e.label}',
          ),
      ];
      final eventIds = eventSuggestions.map((e) => e.id).toSet();
      // Built once per query, not per candidate: mergedRecent() allocates
      // and sorts, and it is capped at 30 entries.
      final recency = <String, int>{
        for (final (position, recent) in _reading.mergedRecent().indexed)
          recent.path: position,
      };
      // Bare `[[` / `@` shows recently-opened notes instead of "No
      // matches" — the recency list was already computed and only ever
      // used as a tiebreaker.
      if (q.isEmpty) {
        final byPath = index?.notesByPath ?? const <String, NoteRef>{};
        return [
          ...eventSuggestions,
          for (final recent in _reading.mergedRecent().take(8))
            if (byPath[recent.path] case final NoteRef n)
              MentionSuggestion(
                id: n.id,
                title: n.title,
                noteKind: n.kind,
                subtitle: mentionSubtitle(n),
              ),
        ];
      }
      bool matches(String s) => foldAccents(s).contains(q);
      final mentionText = richController.text;
      final mentionSelection = richController.selection;
      bool cancelled() =>
          !mounted ||
          vault != v ||
          richController.text != mentionText ||
          richController.selection != mentionSelection;
      final matchedNotes = await _mentionQueryCache.queryAsync(
        index,
        q,
        recency,
        excludedIds: eventIds,
        revision: workspace.indexRevision,
        isCancelled: cancelled,
      );
      if (cancelled()) return <MentionSuggestion>[];
      final suggestions = [
        ...eventSuggestions,
        ...matchedNotes
            .take(8)
            .map(
              (n) => MentionSuggestion(
                id: n.id,
                title: n.title,
                noteKind: n.kind,
                subtitle: mentionSubtitle(n),
              ),
            ),
      ];
      // `[[` also completes existing tags into concepts; `@` stays notes.
      if (kind == AutocompleteTriggerKind.wikiLink) {
        final tags = <String>{
          for (final n in index?.notes ?? const <NoteRef>[])
            if (!eventIds.contains(n.id)) ...n.tags,
        }.where(matches).toList()..sort();
        suggestions.addAll(
          tags
              .take(8)
              .map(
                (t) => MentionSuggestion(
                  id: t,
                  title: t,
                  kind: MentionKind.concept,
                ),
              ),
        );
      }
      // Let either trigger create a person or an ordinary note without
      // forcing a near match to an existing page.
      final typed = query.trim();
      if (typed.isNotEmpty &&
          !suggestions.any(
            (s) => s.title.toLowerCase() == typed.toLowerCase(),
          )) {
        for (final kind in ['person', 'note']) {
          suggestions.add(
            MentionSuggestion(
              id: typed,
              title: typed,
              noteKind: kind,
              subtitle: 'Create $kind',
              create: true,
            ),
          );
        }
      }
      return suggestions;
    },
    onCommandSelected: _magic.runMagic,
    onCreateNote: (title, kind) {
      final v = vault;
      if (v == null) return null;
      final direct = 'notes/${safeNoteFileName(title.trim())}.typ';
      final existing =
          findExistingPage(index?.notes ?? const [], title) ??
          index?.notesByPath[direct];
      final id =
          existing?.id ??
          v.allocateNoteId(
            title,
            knownIds: index?.notes.map((note) => note.id).toSet() ?? <String>{},
          );
      return (
        id: id,
        create: () async {
          if (existing != null) return;
          if (!identical(vault, v)) throw StateError('Vault changed');
          await workspace.createPage(title, kind: kind, id: id);
          if (mounted) showSnack(context, 'Created $title');
          unawaited(workspace.refreshIndex(always: true));
        },
      );
    },
  );

  Widget _statusPill({
    required Widget child,
    Key? key,
    bool interactive = false,
  }) => IgnorePointer(
    ignoring: !interactive,
    key: key,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(bottom: kSpace4),
        child: Material(
          key: interactive ? _taskClockBounds : null,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          elevation: kElevation2,
          borderRadius: BorderRadius.circular(kRadiusLarge),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 360),
            padding: const EdgeInsets.fromLTRB(
              kSpace16,
              kSpace8,
              kSpace16,
              kSpace8,
            ),
            child: child,
          ),
        ),
      ),
    ),
  );

  Widget _statusBanner(Vault? v, {required bool error}) => ListenableBuilder(
    listenable: Listenable.merge([workspace, workspace.syncProgressTick]),
    builder: (context, _) {
      final openFailed = status.startsWith('$kOpenFailed:');
      final saveFailed = status.startsWith(kSaveFailed);
      final markupLine = mode == 'normal'
          ? richController.syntaxErrorLine
          : null;
      final failed = openFailed || saveFailed || markupLine != null;
      final banner = failed
          ? MaterialBanner(
              key: ValueKey(
                markupLine == null ? 'status-error' : 'markup-error',
              ),
              backgroundColor: Theme.of(context).colorScheme.errorContainer,
              content: Text(
                markupLine != null && !openFailed && !saveFailed
                    ? 'This page has broken markup on line $markupLine.'
                    : saveFailed
                    ? 'Could not save your page. Your edits are still here.'
                    : status.contains(NewerVaultFormat.said)
                    ? status.substring('$kOpenFailed: '.length)
                    : 'Could not open this vault. Nothing in it was changed.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
              actions: [
                if (openFailed)
                  TextButton(
                    onPressed: () => unawaited(
                      showErrorDetails(
                        context,
                        'Could not open this vault.',
                        status,
                      ),
                    ),
                    child: const Text('Details'),
                  ),
                TextButton(
                  onPressed: () =>
                      markupLine != null && !openFailed && !saveFailed
                      ? _setEditorMode('source')
                      : saveFailed
                      ? unawaited(_save())
                      : unawaited(_vaults.open()),
                  child: Text(
                    markupLine != null && !openFailed && !saveFailed
                        ? 'Open Source'
                        : saveFailed
                        ? 'Retry Save'
                        : 'Retry',
                  ),
                ),
              ],
            )
          : (v != null && (index == null || rebuildProgress != null))
          ? _statusPill(
              key: const ValueKey('status-progress'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    syncing && syncStage != null
                        ? syncStageLabel(syncStage!)
                        : status,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: kSpace4),
                  LinearProgressIndicator(value: rebuildProgress),
                ],
              ),
            )
          : const SizedBox.shrink(key: ValueKey('status-none'));
      return AnimatedSwitcher(
        key: error ? null : _statusPillBounds,
        duration: kMotionStatus,
        child: failed == error
            ? banner
            : const SizedBox.shrink(key: ValueKey('status-none')),
      );
    },
  );

  Widget _homeShell({
    required Vault? v,
    required bool journal,
    required DateTime? currentDaily,
    required String currentTitle,
    String? currentSubtitle,
    required bool desktopManaged,
    required Set<String> documentModes,
    required bool keyboardUp,
    required LinksPanel linksPanel,
    required Widget workArea,
    required bool compactHeight,
  }) {
    final wideNavigation = primaryNavIsWide(context);
    final libraryAdds = mode == 'library'
        ? _libraryShown?.adds(_libraryTab) ?? const <ListAction>[]
        : const <ListAction>[];
    final notesAdd = _libraryShown?.addsInOneMenu(_libraryTab) ?? false;
    final canGoBack =
        _backViews.isNotEmpty || primaryDestination != 0 || mode != 'normal';
    final desktop = isDesktopTarget(Theme.of(context).platform);
    // What belongs to the open page sits in its app bar. On a phone the title
    // keeps its room: the line with the time and the star move into the ⋮, and
    // the Undo and Redo of long pages wait for an edit. The Journal keeps its
    // star in the ⋮ too.
    final page = v != null && note != null && documentModes.contains(mode);
    final currentNote = _magic.currentNoteRef();
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final captureInMenu = page && narrow && !journal;
    final starInMenu = journal || narrow;
    final syncButton = ListenableBuilder(
      listenable: Listenable.merge([
        workspace,
        workspace.syncProgressTick,
        workspace.dirtyNotifier,
      ]),
      builder: (context, _) => SyncIconButton(
        // Wide windows say it in words: saved or not, and whether the vault
        // syncs (desktop persona round). Only where the app bar has room for
        // the words beside the other actions (800 px overflowed).
        showLabel:
            wideNavigation &&
            MediaQuery.sizeOf(context).width >= kSyncLabelMinWidth,
        saved: documentModes.contains(mode) && note != null
            ? !workspace.dirtyNotifier.value
            : null,
        syncing: syncing,
        waitingForServer: syncStageWaitsForServer(syncStage),
        vaultOpen: v != null,
        storageHealthy: storageHealthy ?? true,
        configured: cloud?.isReady ?? false,
        desktopManaged: desktopManaged,
        error: syncError,
        conflicts: syncConflicts.length,
        result: lastSync,
        pairedDevices: _p2p.pairedDeviceCount,
        onPressed: _sync.showSyncDashboard,
      ),
    );
    return PopScope<void>(
      canPop: !canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        // A database draws its own header row (title, search, menu), so
        // the shell bar would be a second one above it.
        appBar: mode == 'database' && _databaseController != null
            ? null
            : PageHeader(
                compact: compactHeight,
                // Four buttons on a phone: the title takes the gaps too.
                titleSpacing: narrow ? 0 : null,
                // No header Search or More: both are places in the nav bar
                // (W66.N17 for More).
                // The slot is always there, so the title never jumps when the
                // back button appears (e.g. stepping from today to another day).
                // The Library itself has no arrow: it is a place of the bar.
                leading:
                    canGoBack &&
                        !(mode == 'library' && _backViews.isEmpty) &&
                        (!desktop ||
                            _backViews.isNotEmpty ||
                            mode == 'graph' ||
                            mode == 'database')
                    ? BackButton(onPressed: _back)
                    : const SizedBox.shrink(),
                titleWidget: journal
                    ? Padding(
                        padding: EdgeInsets.only(left: wideNavigation ? 25 : 0),
                        // Never cut: a narrow phone with every button shown.
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Journal'),
                        ),
                      )
                    : mode == 'library' || mode == 'database'
                    ? LibraryTitle(
                        entry: vaultRegistry?.active,
                        actions: _placeActions,
                      )
                    : mode == 'graph'
                    ? const Text('Graph')
                    : documentModes.contains(mode) && currentDaily != null
                    // The date alone (no day arrows): it opens the calendar.
                    ? _swipeDay(
                        Tooltip(
                          message: 'Calendar',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(kRadiusSmall),
                            onTap: () => unawaited(_showCalendarPicker()),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: ValueListenableBuilder<bool>(
                                  valueListenable: workspace.dirtyNotifier,
                                  builder: (context, dirty, _) => Padding(
                                    padding: EdgeInsets.only(
                                      left: wideNavigation ? 25 : 0,
                                    ),
                                    child: CompactDateTitle(
                                      day: currentDaily,
                                      dirty: dirty,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : ValueListenableBuilder<bool>(
                        valueListenable: workspace.dirtyNotifier,
                        builder: (context, dirty, _) {
                          final text = dirty ? '$currentTitle •' : currentTitle;
                          if (currentSubtitle == null) return BarTitle(text);
                          final title = Text(
                            text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          );
                          return Column(
                            key: const Key('entity-app-bar-title'),
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              Text(
                                currentSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          );
                        },
                      ),
                actions: [
                  // On a phone it makes room for Undo or Redo: then Processing
                  // is in the page's ⋮ menu.
                  ListenableBuilder(
                    listenable: _plainHistoryRevision,
                    builder: (context, _) => page && narrow && _historyInBar
                        ? const SizedBox.shrink()
                        : ProcessingBadge(
                            jobs: _processingJobs,
                            onOpen: () => unawaited(_showProcessing()),
                          ),
                  ),
                  // The Journal has these beside its heading.
                  if (mode != 'library' && !journal && !captureInMenu)
                    _captureButton(),
                  if (journal)
                    IconButton(
                      tooltip: 'Choose journal date',
                      onPressed: () => unawaited(_showCalendarPicker()),
                      icon: const Icon(AppIcons.calendarDate),
                    ),
                  if (mode == 'normal' &&
                      _usePlainLongEditor &&
                      v != null &&
                      !journal)
                    _plainHistoryButtons(whenUsable: narrow),
                  if (journal) syncButton,
                  if (documentModes.contains(mode))
                    PopupMenuButton<String>(
                      tooltip: 'Read or edit',
                      icon: Icon(switch (mode) {
                        'read' => Icons.chrome_reader_mode_outlined,
                        'preview' => Icons.preview_outlined,
                        'source' => Icons.code,
                        'split' => Icons.vertical_split,
                        _ => AppIcons.edit,
                      }),
                      onSelected: (value) {
                        if (value == 'split') {
                          unawaited(_runShellAction(_ShellAction.split));
                        } else {
                          _setEditorMode(value);
                        }
                      },
                      itemBuilder: (_) => [
                        for (final (value, label, icon) in const [
                          // Surface: pageViews
                          ('normal', 'Edit', AppIcons.edit),
                          // Surface: pageViews
                          ('read', 'Read', Icons.chrome_reader_mode_outlined),
                          // Surface: pageViews
                          ('preview', 'Preview', Icons.preview_outlined),
                          // Surface: pageViews
                          ('source', 'Source', Icons.code),
                          // Surface: pageViews
                          ('split', 'Split', Icons.vertical_split),
                        ])
                          PopupMenuItem(
                            value: value,
                            height: 48,
                            child: Row(
                              children: [
                                Icon(icon),
                                const SizedBox(width: kSpace12),
                                Expanded(child: Text(label)),
                                if (mode == value) const Icon(Icons.check),
                              ],
                            ),
                          ),
                      ],
                    ),
                  if (!journal) syncButton,
                  if (!notesAdd) ?libraryAddMenu(libraryAdds),
                  if (page && !starInMenu)
                    IconButton(
                      tooltip: _favoriteLabel(currentNote),
                      isSelected:
                          currentNote != null && _isFavorite(currentNote),
                      icon: const Icon(Icons.star_outline),
                      selectedIcon: const Icon(Icons.star),
                      onPressed: currentNote == null
                          ? null
                          : () => unawaited(
                              _runShellAction(_ShellAction.favorite),
                            ),
                    ),
                  if (page)
                    ListActionsButton(
                      key: const ValueKey('page-actions'),
                      tooltip: 'Page actions',
                      // Upright: the lying dots are More in the main bar.
                      icon: const Icon(AppIcons.overflowVertical, size: kIcon),
                      actions: () => _pageActions(
                        linksPanel,
                        favorite: starInMenu,
                        capture: captureInMenu,
                        narrow: narrow,
                      ),
                    ),
                ],
              ),
        floatingActionButton:
            primaryDestination == 2 && !keyboardUp && libraryAdds.isNotEmpty
            ? Padding(
                padding: EdgeInsets.only(
                  bottom: _runningTask == null ? 0 : kTimerBarRoom,
                ),
                child: libraryAddButton(libraryAdds, menu: notesAdd),
              )
            : null,
        bottomNavigationBar: wideNavigation
            ? null
            : PrimaryNavigationBar(
                selectedIndex: primaryDestination,
                onSelected: (destination) {
                  if (destination == 4) {
                    unawaited(_showMoreMenu());
                  } else {
                    unawaited(_selectDestination(destination));
                  }
                },
              ),
        body: wideNavigation
            ? Row(
                children: [
                  PrimaryNavigationRail(
                    selectedIndex: primaryDestination,
                    onSelected: (destination) {
                      if (destination == 4) {
                        unawaited(_showMoreMenu());
                      } else {
                        unawaited(_selectDestination(destination));
                      }
                    },
                    compactHeight: compactHeight,
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: workArea),
                ],
              )
            : workArea,
      ),
    );
  }

  (Widget?, Widget) _entityPage(
    NoteRef currentNote,
    Widget documentContent, {
    required Widget content,
    required List<String> backlinks,
    required List<String> citedIn,
    required Object? citeKey,
    required DateTime? currentDaily,
    required bool isEntity,
    required LinkResolver? resolver,
    required bool keyboardUp,
  }) {
    Widget? dailyReferences;
    final v = vault;
    LinkedReferences? referencesWith(
      ValueChanged<String> onOpenPath, {
      bool expanded = false,
    }) => (backlinks.isEmpty && citedIn.isEmpty) || v == null
        ? null
        : LinkedReferences(
            title: currentNote.kind == 'paper' ? 'Thoughts elsewhere' : null,
            imageResolver: _readAsset,
            backlinks: backlinks,
            index: index,
            targets: {
              currentNote.id,
              currentNote.title,
              ...currentNote.aliases,
            }.map((t) => t.toLowerCase()).toSet(),
            readSource: v.storage.readText,
            onOpenPath: onOpenPath,
            parts: _pagePartsOf(sourceController.text),
            citedIn: citedIn,
            citeKey: citeKey is String ? citeKey : null,
            initiallyExpanded: expanded,
          );
    final references = referencesWith(_openPath);
    // Entity pages (not papers, whose "Thoughts elsewhere" lead the page)
    // open their references from the Mentioned chip in a sheet instead of a
    // fixed panel: the panel repeated the chip and took a fifth of the screen.
    final referencesInSheet = isEntity && currentNote.kind != 'paper';
    Future<void> openReferencesSheet() => showAppSheet<void>(
      context,
      builder: (sheetContext) => AppSheet.body(
        title: currentNote.title,
        child: referencesWith((path) {
          Navigator.pop(sheetContext);
          _openPath(path);
        }, expanded: true)!,
      ),
    );
    final plainContent = documentContent;
    // The daily dock shows them in a sheet the person opened to read them,
    // so there they start expanded; the panel under a page starts collapsed.
    if (currentDaily != null && references != null) {
      dailyReferences = referencesWith(_openPath, expanded: true);
    }
    final headerColumns = [
      const TableColumn('Title', ColumnType.text, readOnly: true),
      if (isEntity)
        ...columnsForKind(kindOntology, currentNote.kind, [currentNote]),
    ];
    final headerPacks = isEntity ? _headerPackPaths(currentNote.path) : null;
    // Until the pack list has been read the header stays read-only, so a
    // pack note cannot be edited in the moment before its lock is known.
    final headerLock = !isEntity
        ? null
        : headerPacks == null
        ? 'checking'
        : noteLockReason(currentNote, headerPacks);
    final headerPicker = relationPickerFor(
      notes: () => index?.notes ?? const [],
      external: () => _lives.outsideNotes,
      ontology: kindOntology,
      createNote: (title, kind) => _magic.writeEntityNote(title, kind),
    );
    ({String id, String title})? resolveLink(String target) {
      final resolution = resolver?.resolve(target);
      if (resolution?.status != LinkResolutionStatus.resolved) return null;
      final linked = index?.notesByPath[resolution!.path];
      return linked == null || linked.id.isEmpty || linked.title.trim().isEmpty
          ? null
          : (id: linked.id, title: linked.title);
    }

    void changeField(
      String key,
      String Function(String source, TableColumn column) change,
    ) {
      if (headerLock != null) {
        showSnack(context, 'This record is locked.');
        return;
      }
      final column = headerColumns
          .where((column) => column.name == key)
          .firstOrNull;
      if (column == null) return;
      unawaited(
        _mutateNoteHeader(currentNote, (source) => change(source, column)),
      );
    }

    documentContent = LayoutBuilder(
      builder: (_, room) => Column(
        children: [
          if (isEntity)
            // Open Details scroll when they would push the page's text out, as
            // they did with the keyboard up. The closed header always fits.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.min(
                  room.maxHeight,
                  math.max(kMinTapTarget + 1, room.maxHeight - _kPageTextRoom),
                ),
              ),
              child: SingleChildScrollView(
                child: EntityHeader(
                  note: currentNote,
                  onAddParent: _magic.addParent,
                  onAddFamilyParent:
                      currentNote.kind == 'person' &&
                          headerLock == null &&
                          workspace.shows(Surface.entityFamilyTree)
                      ? () => unawaited(
                          _magic.addFamilyParent(
                            currentNote,
                            headerColumns,
                            headerPicker,
                          ),
                        )
                      : null,
                  columns: headerColumns,
                  lockedReason: headerLock,
                  onAddPicture: headerLock == null
                      ? () => _addPersonPicture(currentNote)
                      : null,
                  onSetPictures: headerLock == null
                      ? (pictures) => _mutateNoteHeader(currentNote, (source) {
                          final shown = picturePaths(
                            currentNote.properties[picturesField],
                          );
                          final held = picturePaths(
                            scanNote(
                              currentNote.path,
                              source,
                            ).properties[picturesField],
                          );
                          return replaceNoteProperty(
                            source,
                            picturesField,
                            {
                              ...pictures,
                              // Added since the page was read.
                              ...held.where((path) => !shown.contains(path)),
                            }.join(', '),
                          );
                        })
                      : null,
                  resolveLink: resolveLink,
                  pickRelation: headerPicker,
                  onPropertyChanged: (key, text) => changeField(
                    key,
                    (source, column) => applyTypedProperty(
                      source,
                      currentNote.path,
                      column,
                      text,
                    ),
                  ),
                  // The page can be older than the note: only the change is written.
                  onListChanged: (key, before, after) => changeField(
                    key,
                    (source, column) => applyListChange(
                      source,
                      currentNote.path,
                      column,
                      before,
                      after,
                      resolve: resolveLink,
                    ),
                  ),
                  extensionActions: [
                    if (index case final index?)
                      for (final extension in _extensions)
                        for (final line in extension.pageActions(
                          index,
                          currentNote,
                        ))
                          (line, () => unawaited(line.open(_host))),
                  ],
                  onOpenTimeline: index == null
                      ? null
                      : () => showAppSheet<void>(
                          context,
                          builder: (context) => AppSheet.body(
                            title: currentNote.title,
                            child: EntityTimeline(
                              entity: currentNote,
                              index: index!,
                              resolver: workspace.linkResolver,
                              onOpenPath: (path) {
                                Navigator.pop(context);
                                _openPath(path);
                              },
                            ),
                          ),
                        ),
                  onGithubChanged: (value) =>
                      _setNoteProperty(currentNote, 'github', value.trim()),
                  onEditDetails: _editCurrentMetadata,
                  onFillInfo: !workspace.shows(Surface.entityFillInfo)
                      ? null
                      : () async {
                          try {
                            await workspace.requestFill(currentNote);
                            if (mounted) {
                              showSnack(
                                context,
                                'Fill info requested. The draft appears in Incoming '
                                'after your computer has made it.',
                              );
                            }
                          } catch (error, stack) {
                            _failed('ask for it', error, stack);
                          }
                        },
                  relationships: EntityRelationships(
                    note: scanNote(currentNote.path, _currentSource()),
                    index: index,
                    indexRevision: workspace.indexRevision,
                    onAdd: _magic.addParent,
                    onAddChild: () => unawaited(_magic.addChild()),
                    onRemove: (id) => _magic.updatePartOf(id, remove: true),
                    onOpen: _openPath,
                    onOpenMentions: references == null || !referencesInSheet
                        ? null
                        : () => unawaited(openReferencesSheet()),
                    onOpenKindTable: (kind) => unawaited(
                      _openEntityKindTable(kind, partOfId: currentNote.id),
                    ),
                    ontology: kindOntology,
                    kindTitle: (kind) =>
                        pluralLabelForKind(kind) == kUnnamedKind
                        ? kind
                        : pluralLabelForKind(kind),
                    onOpenRelationTable: (kind, field) => unawaited(
                      _openEntityKindTable(
                        kind,
                        linksTo: (
                          field: field,
                          id: currentNote.id,
                          title: currentNote.title,
                        ),
                      ),
                    ),
                  ),
                  onOpenBoard: v != null && index != null
                      ? () => Navigator.of(context).push(
                          // Surface: entityBoard
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                _unifiedBoard(currentNote, v, index!),
                          ),
                        )
                      : null,
                  imageResolver: _readAsset,
                  onOpenUrl: _openUrl,
                  onChangeKindIcon: () async {
                    final entry = kindRegistry.value[currentNote.kind];
                    final icon = await showKindIconPicker(
                      context,
                      entry is Map && entry['icon'] is String
                          ? entry['icon'] as String
                          : null,
                    );
                    if (icon == null || !mounted || !identical(vault, v)) {
                      return;
                    }
                    try {
                      await workspace.configureKind(
                        currentNote.kind,
                        icon: icon,
                        label: labelForKind(currentNote.kind) == kUnnamedKind
                            ? currentNote.kind
                            : labelForKind(currentNote.kind),
                      );
                    } catch (error, stack) {
                      _failed('save the icon', error, stack);
                    }
                  },
                ),
              ),
            ),
          Expanded(
            // The same slot with and without the panel: it goes when the
            // keyboard comes, and an editor that moves in the tree is a new one,
            // without the cursor and the keyboard the tap just asked for.
            child: LayoutBuilder(
              builder: (context, constraints) {
                final page = Expanded(
                  key: const ValueKey('page-content'),
                  child: content,
                );
                if (references == null ||
                    keyboardUp ||
                    currentDaily != null ||
                    referencesInSheet) {
                  return Column(children: [page]);
                }
                // The references panel may take at most 40% of what is left
                // under the header, so the page text always stays visible
                // (on the P30 it used to squeeze the editor to nothing).
                final panel = ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.4,
                  ),
                  child: references,
                );
                // Paper pages: thoughts elsewhere first, then the page.
                return Column(
                  children: currentNote.kind == 'paper'
                      ? [panel, page]
                      : [page, panel],
                );
              },
            ),
          ),
        ],
      ),
    );
    // A daily has no header: keep the editor's slot so it is not rebuilt
    // when its references appear.
    if (currentDaily != null && !isEntity) documentContent = plainContent;
    return (dailyReferences, documentContent);
  }

  (int, int, Widget?, Widget?, Widget) _dailyPage(
    DateTime currentDaily,
    Widget documentContent, {
    required String? current,
    required List<String> backlinks,
    required Widget? dailyReferences,
    required List<PageFormatFinding> formatFixes,
    required int reviewCount,
    required bool isTodayDocument,
    required bool keyboardUp,
  }) {
    var incomingTotal = 0;
    var referenceTotal = 0;
    Widget? incomingView;
    Widget? referencesView;
    final day = isoDay(currentDaily);
    final isToday = day == isoDay(DateTime.now());
    final external = _lives.incoming(day, pending: isToday);
    if (isToday) {
      external.addAll(githubConflictNotes(workspace.githubConflicts));
      external.addAll(_lives.taskIncoming(index?.tasks ?? const [], day));
    }
    for (final mount in workspace.mounts) {
      if (mount.source.extra['botVault'] != true) continue;
      // Not asked before the answers given on the bot's page are known.
      final answered = switch (mount.source.path) {
        final root? => _botAnswers.of(root, workspace.indexRevision),
        null => null,
      };
      if (answered == null) continue;
      external.addAll(
        botIncomingOnDay(index, {
          mount.id,
        }).where((note) => !answered.contains(botItemId(note))),
      );
    }
    incomingTotal =
        incomingOnDay(index, day).length +
        external.length +
        reviewCount +
        formatFixes.length;
    final extensionLines = [
      if (index case final index?)
        for (final extension in _extensions) ...extension.dayLines(index),
    ];
    referenceTotal =
        (dailyReferences == null ? 0 : backlinks.length) +
        extensionLines.length;
    if (incomingTotal > 0) {
      incomingView = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (formatFixes.isNotEmpty)
            Builder(
              // Surface: lineHints
              builder: (context) => ListTile(
                key: const ValueKey('format-fixes'),
                dense: true,
                minTileHeight: 48,
                title: Text(
                  '${formatFixes.length} formatting ${formatFixes.length == 1 ? 'fix' : 'fixes'}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).pop();
                  _enrich.fixDayFormat(current!, formatFixes);
                },
              ),
            ),
          if (reviewCount > 0)
            Builder(
              // Surface: moreReview
              builder: (context) => ListTile(
                key: const ValueKey('review-lines'),
                dense: true,
                minTileHeight: 48,
                title: Text(
                  '$reviewCount ${reviewCount == 1 ? 'line' : 'lines'} to review',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).pop();
                  _incomingSheet.showEnrichIncoming(
                    day: current?.startsWith('daily/') == true ? null : current,
                  );
                },
              ),
            ),
          Builder(
            builder: (context) => ScreenshotStrip(
              index: index,
              day: day,
              onOpenPath: _openPath,
              imageResolver: _readAsset,
              incoming: true,
              external: external,
              onDecide: (note, action) {
                // The Undo message would hide under the open sheet.
                if (action == 'removed') Navigator.of(context).pop();
                unawaited(_incoming.answerIncoming(note, action));
              },
            ),
          ),
          Builder(
            // Surface: moreReview
            builder: (context) => ListTile(
              key: const ValueKey('incoming-open'),
              title: const Text('Incoming suggestions'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).pop();
                _incomingSheet.showEnrichIncoming();
              },
            ),
          ),
        ],
      );
    }
    if (referenceTotal > 0) {
      referencesView = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final line in extensionLines)
            Builder(
              builder: (context) => ListTile(
                key: ValueKey(line.key),
                title: Text(line.surface.label),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (line.count case final count?) Text('$count'),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  unawaited(line.open(_host));
                },
              ),
            ),
          ?dailyReferences,
        ],
      );
    }
    if (!isTodayDocument) {
      final dailyEditor = documentContent;
      documentContent = Column(
        children: [
          Expanded(child: dailyEditor),
          PastDayDock(
            typing: keyboardUp,
            day: currentDaily,
            counts: {
              TodaySection.incoming: incomingTotal,
              TodaySection.refs: referenceTotal,
            },
            sections: {
              if (incomingTotal > 0)
                TodaySection.incoming: (_) => incomingView!,
              if (referenceTotal > 0) TodaySection.refs: (_) => referencesView!,
            },
          ),
        ],
      );
    }
    return (
      incomingTotal,
      referenceTotal,
      incomingView,
      referencesView,
      documentContent,
    );
  }
}
