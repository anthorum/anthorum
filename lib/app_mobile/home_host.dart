part of '../app_mobile.dart';

/// The home screen as its flows see it: one class behind the small interface
/// each of them names.
class _HomeHost
    implements
        HomeHost,
        ExtensionHost,
        AudioHost,
        MarkdownImportHost,
        RepoMapHost,
        UpdateHost,
        ReadingHost,
        ReviewHost,
        ArticleLinksHost,
        LibraryAddHost,
        DueOfferHost,
        HighlightsHost,
        BookImportHost,
        ModuleHost,
        VaultImportHost,
        SyncHost,
        SettingsHost,
        MagicHost,
        ShareHost,
        P2pHost,
        SearchHost,
        AttachmentHost,
        DocumentHost,
        AddToNoteHost,
        EnrichHost,
        IncomingHost,
        GraphHost,
        KnowledgeHost,
        WebSaveHost,
        VaultLifecycleHost,
        SharesHost,
        GroupHost,
        VaultPageHost,
        EnrichLedgerHost,
        EnrichAnswersHost,
        ProposalsHost,
        IncomingScreenHost,
        ProjectVaultHost,
        DoHost {
  _HomeHost(this._s) : context = _s.context;

  final _HomeScreenState _s;

  @override
  final BuildContext context;

  @override
  bool get mounted => _s.mounted;

  @override
  bool get onDevice => _s.widget.onDevice;

  @override
  WorkspaceController get workspace => _s.workspace;

  @override
  VaultRegistry? get vaultRegistry => _s.vaultRegistry;

  @override
  set vaultRegistry(VaultRegistry? value) => _s.vaultRegistry = value;

  @override
  bool get dirty => _s.dirty;

  @override
  VaultStorage get storage => _s.vault!.storage;

  @override
  VaultStorage get markedStorage => _s.vault!.markedStorage;

  @override
  Iterable<NoteRef> get notes => _s.index?.notes ?? const [];

  @override
  bool get notesReady => _s.index != null;

  @override
  String get deviceId => _s.vaultRegistry?.deviceId ?? 'unknown';

  @override
  Map<String, String> get listPrefs => _s.vaultRegistry?.shelfPrefs ?? const {};

  @override
  void keepListPrefs(Map<String, String> prefs) => _s._keepShelfPrefs(prefs);

  @override
  Future<void> openKindTable(String kind, {String? viewId}) =>
      _s._openEntityKindTable(kind, viewId: viewId);

  @override
  void rebuild(VoidCallback fn) => _s._rebuild(fn);

  @override
  Future<bool> save({bool syncAfter = true}) => _s._save(syncAfter: syncAfter);

  @override
  Future<void> openPath(String path) => _s._openPath(path);

  @override
  String currentSource() => _s._currentSource();

  @override
  void queueCloudSync() => _s._queueCloudSync();

  @override
  void failed(String doing, Object error, StackTrace stack) =>
      _s._failed(doing, error, stack);

  @override
  void applyMagic(MagicRequest request) => _s._magic.applyMagic(request);

  @override
  Map<String, Future<void>> get attachTasks => _s._attachTasks;

  @override
  Future<Uint8List> compilePdf({
    required String source,
    required Map<String, Uint8List> files,
    String paper = 'a4',
  }) => _s._compilePdf(source: source, files: files, paper: paper);

  @override
  Future<void> deletePage(NoteRef ref) => _s._reading.deletePage(ref);

  @override
  Future<void> handOutPdf(String name, Uint8List pdf) =>
      _s._handOutPdf(name, pdf);

  @override
  int get openGeneration => _s._openGeneration;

  @override
  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView = true,
    String? searchQuery,
    int? searchOffset,
  }) => _s._openNote(
    path,
    heading: heading,
    passage: passage,
    generation: generation,
    rememberView: rememberView,
    searchQuery: searchQuery,
    searchOffset: searchOffset,
  );

  @override
  Map<String, File> get pendingAttach => _s._pendingAttach;

  @override
  void processingJobWritten(Vault currentVault, String path) =>
      _s._processingJobWritten(currentVault, path);

  @override
  Future<void> refreshNoteAssets(String source, {bool force = false}) =>
      _s._refreshNoteAssets(source, force: force);

  @override
  Future<Set<String>> searchPaths(String query) => _s._searchPaths(query);

  @override
  Future<bool> shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  }) => _s._share.shareFileBytes(
    name,
    bytes,
    extension: extension,
    mimeType: mimeType,
  );

  @override
  Future<void> showIncoming(IncomingPart part) =>
      _s._incomingScreen.show(start: part);

  @override
  Future<void> showProcessing() => _s._showProcessing();

  @override
  ProcessingJobs get processingJobs => _s._processingJobs;

  @override
  Listenable get dayChanges => _s._dayChanges;

  @override
  List<NoteRef> dayNotes(String day) => _s._dayNotes(day);

  @override
  Future<void> answerIncoming(NoteRef note, String action) =>
      _s._incoming.answerIncoming(note, action);

  @override
  Future<void> cleanImportedPages() => _s._settings.cleanImportedPages();

  @override
  int get problemCount => _s._knowledge.problems.length;

  @override
  Future<void> showProblems() =>
      _s._knowledge.showKnowledge(initialView: KnowledgeView.problems);

  @override
  Future<Uint8List?> readAsset(String path) => _s._readAsset(path);

  @override
  Future<void> reviewSyncConflicts() => _s._sync.reviewConflicts();

  @override
  Future<MarkdownTypstResult> Function({
    String? baseUrl,
    required String markdown,
    required String title,
  })?
  get markdownConverterForTesting => _s.markdownConverterForTesting;

  @override
  void openUrl(String url) => _s._openUrl(url);

  @override
  VaultEntry? get activeRegistryEntry => _s._activeRegistryEntry;

  @override
  List<BackView> get backViews => _s._backViews;

  @override
  void enterView(String next) => _s._enterView(next);

  @override
  void loadSource(String source) => _s._loadSource(source);

  @override
  String get mode => _s.mode;

  @override
  set mode(String value) => _s.mode = value;

  @override
  Future<bool> openToday() => _s._openToday();

  @override
  int get primaryDestination => _s.primaryDestination;

  @override
  set primaryDestination(int value) => _s.primaryDestination = value;

  @override
  void queueAutosave() => _s._queueAutosave();

  @override
  Future<void> setNoteProperty(NoteRef note, String name, String value) =>
      _s._setNoteProperty(note, name, value);

  @override
  Future<void> setReadStatus(NoteRef note, String status) =>
      _s._setReadStatus(note, status);

  @override
  Future<String?> askText(String title, {String? initialValue}) =>
      _s._magic.askText(title, initialValue: initialValue);

  @override
  Future<NoteRef?> chooseEntity({String? initialName}) =>
      _s._magic.chooseEntity(initialName: initialName);

  @override
  String currentTitle(String? current) => _s._currentTitle(current);

  @override
  bool get enrichAutoWrite => _s._enrich.enrichAutoWrite;

  @override
  Future<void> refreshArticleJobs() => _s._refreshArticleJobs();

  @override
  AnthorumEditingController get richController => _s.richController;

  @override
  void showProcessingQueued() => _s._showProcessingQueued();

  @override
  String? get webSaver => _s._webSave.webSaver;

  @override
  void showPageQueued() => _s._webSave.showPageQueued();

  @override
  void acceptRichSource(String source) => _s._acceptRichSource(source);

  @override
  Future<void> logReading(
    String title, {
    String? rating,
    String? url,
    String verb = 'Read',
  }) => _s._reading.logReading(title, rating: rating, url: url, verb: verb);

  @override
  Future<String> newBookPage(
    Vault opened,
    HighlightedBook book,
    String source,
  ) => _s._highlights.newBookPage(opened, book, source);

  @override
  Future<void> openAttachment(
    String path, {
    Passage? initialPassage,
    bool asPaper = true,
    bool createPaper = false,
  }) => _s._attachments.openAttachment(
    path,
    initialPassage: initialPassage,
    asPaper: asPaper,
    createPaper: createPaper,
  );

  @override
  Future<void> openPackVault(ModulePack pack) => _s._vaults.openPackVault(pack);

  @override
  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry) =>
      _s._databaseForVault(entry);

  @override
  Future<void> askKeepSyncingOnce() => _s._p2p.askKeepSyncingOnce();

  @override
  Future<String?> existingBackup(String? location) =>
      _s._vaults.existingBackup(location);

  @override
  Directory? get localVaultDirectory => _s._localVaultDirectory;

  @override
  Future<void> setLiveOn(bool on) => _s._p2p.setLiveOn(on);

  @override
  Future<void> showSyncOverview() => _s._p2p.showSyncOverview();

  @override
  void startCloudPolling() => _s._startCloudPolling();

  @override
  bool get androidSelfUpdatable => _s._update.androidSelfUpdatable;

  @override
  BatteryMode? get batteryMode => _s._batteryMode;

  @override
  Future<void> checkForUpdates({required bool silent}) =>
      _s._update.checkForUpdates(silent: silent);

  @override
  Future<bool> convertPdfFile(
    NoteRef paper,
    PdfDocument document, {
    required void Function() closeReader,
  }) =>
      _s._bookImport.convertPdfFile(paper, document, closeReader: closeReader);

  @override
  CsvRowCounts get csvRowCounts => _s._csvRowCounts;

  @override
  int get destinationGeneration => _s._destinationGeneration;

  @override
  set destinationGeneration(int value) => _s._destinationGeneration = value;

  @override
  Future<void> exportCalendar() => _s._share.exportCalendar();

  @override
  Future<void> importBookFile() => _s._bookImport.importBookFile();

  @override
  Future<void> importHighlights({({String name, Uint8List bytes})? picked}) =>
      _s._highlights.importHighlights(picked: picked);

  @override
  Future<void> switchVault(VaultEntry entry) => _s._vaults.switchVault(entry);

  @override
  Future<void> importVaultFolder() => _s._vaultImport.importVaultFolder();

  @override
  Future<void> installRegistryPack(RegistryEntry entry) =>
      _s._modules.installRegistryPack(entry);

  @override
  Future<void> migrateNamespaces({String? noteId}) =>
      _s._migrateNamespaces(noteId: noteId);

  @override
  void Function(ThemeMode)? get onThemeModeChanged => _s._onThemeModeChanged;

  @override
  Future<void> openAudioAsset(
    String assetPath, {
    AudioTab? tab,
    bool open = true,
    bool shared = false,
    String? sourceApp,
  }) => _s._audio.openAudioAsset(
    assetPath,
    tab: tab,
    open: open,
    shared: shared,
    sourceApp: sourceApp,
  );

  @override
  int get pairedDeviceCount => _s._p2p.pairedDeviceCount;

  @override
  Future<void> rebuildIndex({bool force = false}) =>
      _s._rebuildIndex(force: force);

  @override
  Future<void> relinkVault() => _s._markdownImport.relinkVault();

  @override
  void rememberView({
    KnowledgeView? knowledge,
    String? searchQuery,
    bool today = false,
    String? page,
  }) => _s._rememberView(
    knowledge: knowledge,
    searchQuery: searchQuery,
    today: today,
    page: page,
  );

  @override
  Set<String> get reservedTaskIds => _s._reservedTaskIds;

  @override
  Future<void> runBulkRewrite({
    required String title,
    required String confirmLabel,
    required String pastTense,
    required String nothingToDo,
    required String Function(String) transform,
  }) => _s._runBulkRewrite(
    title: title,
    confirmLabel: confirmLabel,
    pastTense: pastTense,
    nothingToDo: nothingToDo,
    transform: transform,
  );

  @override
  Future<void> showKnowledge({
    KnowledgeView initialView = KnowledgeView.search,
    String? initialQuery,
  }) => _s._knowledge.showKnowledge(
    initialView: initialView,
    initialQuery: initialQuery,
  );

  @override
  Future<void> showModules({void Function()? onChosen}) =>
      _s._modules.showModules(onChosen: onChosen);

  @override
  Future<void> showSemanticSearch() => _s._showSemanticSearch();

  @override
  Future<void> showShares() => _s._shares.showShares();

  @override
  Future<void> showSyncDashboard() => _s._sync.showSyncDashboard();

  @override
  void showVaults({void Function()? onAction}) =>
      _s._showVaults(onAction: onAction);

  @override
  Future<void> syncNow({String trigger = 'manual', bool prompt = true}) =>
      _s._sync.syncNow(trigger: trigger, prompt: prompt);

  @override
  TaskScheduler get taskScheduler => _s.taskScheduler;

  @override
  ThemeMode get themeMode => _s._themeMode;

  @override
  Future<void> updateModule(InstalledModule module) =>
      _s._modules.updateModule(module);

  @override
  Future<String?> chooseCitation() => _s._addToNote.chooseCitation();

  @override
  Future<void> createReport() => _s._addToNote.createReport();

  @override
  Widget dialogField(
    TextEditingController controller, {
    required String label,
    String? hint,
    String? helper,
    bool autofocus = false,
    bool obscureText = false,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    List<String>? autofillHints,
    void Function(String)? onChanged,
    void Function(String)? onSubmitted,
    bool plain = false,
  }) => _s._dialogField(
    controller,
    label: label,
    hint: hint,
    helper: helper,
    autofocus: autofocus,
    obscureText: obscureText,
    keyboardType: keyboardType,
    textInputAction: textInputAction,
    autofillHints: autofillHints,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    plain: plain,
  );

  @override
  Future<void> insertAttachment({bool photo = false}) =>
      _s._addToNote.insertAttachment(photo: photo);

  @override
  Future<void> insertAudio() => _s._audio.insertAudio();

  @override
  Future<bool> mutateNoteHeader(
    NoteRef note,
    String Function(String) transform,
  ) => _s._mutateNoteHeader(note, transform);

  @override
  ({Map<String, Uint8List> files, String mainRel, String path, String rel})?
  get projectPreview => _s._projectPreview;

  @override
  Future<void> saveLinksAsArticles() => _s._articleLinks.saveLinksAsArticles();

  @override
  TextEditingController get sourceController => _s.sourceController;

  @override
  Future<void> shareWithSomeone() => _s._sharePlace();

  @override
  Future<void>? get assetLoadFuture => _s._assetLoadFuture;

  @override
  int get assetRevision => _s._assetRevision;

  @override
  AtlasState get atlas => _s._graph.atlas;

  @override
  Future<NoteRef?> chooseNote({
    String? kind,
    bool create = false,
    String? heading,
  }) => _s._magic.chooseNote(kind: kind, create: create, heading: heading);

  @override
  void magicFeedback(String message) => _s._magic.magicFeedback(message);

  @override
  String previewSource() => _s._previewSource();

  @override
  Future<void> runMagic(MagicAction action) => _s._magic.runMagic(action);

  @override
  Future<void> showTypstHelp({String? error}) =>
      _s._settings.showTypstHelp(error: error);

  @override
  GlobalKey<EditorState> get sourceEditorKey => _s.sourceEditorKey;

  @override
  AudioFlow get audio => _s._audio;

  @override
  Map<String, Uint8List> typstFiles() => _s._typstFiles();

  @override
  int get controllerRevision => _s._controllerRevision;

  @override
  set controllerRevision(int value) => _s._controllerRevision = value;

  @override
  void flushTyping() => _s._flushTyping();

  @override
  bool get inFront => _s._inFront;

  @override
  GlobalKey<VirtualPlainEditorState> get plainEditorKey => _s._plainEditorKey;

  @override
  Future<void> sharePdfBytes(String name, Uint8List pdf) =>
      _s._share.sharePdfBytes(name, pdf);

  @override
  ActionableSidecarSummary get actionableSidecars => _s._actionableSidecars;

  @override
  Future<void> appendIncomingDecision(Vault v, String device, Decision row) =>
      _s._incoming.appendIncomingDecision(v, device, row);

  @override
  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf = const [],
  }) => _s._magic.createEntity(
    initialName: initialName,
    initialKind: initialKind,
    partOf: partOf,
  );

  @override
  Future<bool> decideAgentProposal(AgentProposal proposal, bool accept) =>
      _s._incoming.decideAgentProposal(proposal, accept);

  @override
  Future<bool> decideAudioProposal(AudioProposal proposal, bool accept) =>
      _s._incoming.decideAudioProposal(proposal, accept);

  @override
  Future<bool> decideFill(FillDraft draft, bool accept) =>
      _s._incoming.decideFill(draft, accept);

  @override
  Future<bool> decideIncoming(NoteRef note, String action) =>
      _s._incoming.decideIncoming(note, action);

  @override
  ExtensionLife get extensions => _s._lives;

  @override
  Future<void> get enrichLedgerWrite => _s._enrichLedger.enrichLedgerWrite;

  @override
  set enrichLedgerWrite(Future<void> value) =>
      _s._enrichLedger.enrichLedgerWrite = value;

  @override
  Future<bool> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh = true,
  }) => _s._enrichAnswers.acceptEnrich(path, mention, target, refresh: refresh);

  @override
  bool get awaitingNotes => _s._awaitingNotes;

  @override
  Future<void> deleteArticle(NoteRef ref, {bool logDeleted = true}) =>
      _s._reading.deleteArticle(ref, logDeleted: logDeleted);

  @override
  (String, EnrichView)? get enrichDecisions => _s._enrich.enrichDecisions;

  @override
  Future<void> enrichOnce(
    Future<void> Function() action, {
    bool wait = false,
    void Function()? onBusy,
  }) => _s._enrichAnswers.enrichOnce(action, wait: wait, onBusy: onBusy);

  @override
  Future<void> importMarkdownArticles() =>
      _s._markdownImport.importMarkdownArticles();

  @override
  Future<ProposalData> loadProposals(Vault v, VaultIndex currentIndex) =>
      _s._proposals.loadProposals(v, currentIndex);

  @override
  List<RecentNote> mergedRecent() => _s._reading.mergedRecent();

  @override
  Future<void> newPage({String kind = 'note'}) => _s._newPage(kind: kind);

  @override
  Future<void> doFind(Find find) => _s._do.open(find);

  @override
  Future<void> showHelp() => _s._do.help();

  @override
  void showSettingsPage([String? title]) =>
      _s._settings.showSettings(open: title);

  @override
  Future<void> showAddDevice() => _s._p2p.showDevices();

  @override
  Future<void> newEntry(Surface surface) => switch (surface) {
    .createEntity => _s._magic.createEntity(),
    .createDocument => _s._documents.newDocument(),
    .vaultsScan => _s._group.addBoxByCode(),
    _ => _s._vaults.openSampleVault(),
  };

  @override
  Future<void> runEntry(Surface surface) =>
      _s._runShellAction(switch (surface) {
        .moreShare => _ShellAction.share,
        .moreGraph => _ShellAction.graph,
        .moreYear => _ShellAction.yearRecap,
        .moreVaults => _ShellAction.vaults,
        .pageFavorite => _ShellAction.favorite,
        .pageSharePdf => _ShellAction.sharePdf,
        .pageDocument => _ShellAction.buildProject,
        .pageNamespace => _ShellAction.namespace,
        .pageVersions => _ShellAction.versions,
        .pageDelete => _ShellAction.deletePage,
        _ => _ShellAction.settings,
      });

  @override
  Future<bool> openDay(DateTime day) => _s._openDay(day);

  @override
  Future<void> openRepoMap(
    GitHubRepoRef repo, {
    List<RepoFileMention> named = const [],
    NoteRef? namedBy,
  }) async {
    final maps = _s._repoMap;
    if (maps == null) return openUrl('https://github.com/${repo.slug}');
    await maps.openRepoMap(repo, named: named, namedBy: namedBy);
  }

  @override
  bool get repoMapsOn => workspace.shows(Surface.todayRepoMap);

  @override
  VaultStorage? get openStorage => _s.vault?.storage;

  @override
  String? get openVaultId => vaultRegistry == null ? null : workspace.entry?.id;

  @override
  VaultIndex? get openIndex => _s.index;

  @override
  bool get vaultBusy => workspace.syncing || workspace.rebuilding;

  @override
  Future<GitHubClient> githubClient() => workspace.githubClient();

  @override
  Future<void> replaceListPrefs(Map<String, String> prefs) async =>
      vaultRegistry?.updateShelfPrefs(prefs);

  @override
  void mapWritten(VaultStorage storage, String path) {
    final v = _s.vault;
    if (v == null || !identical(v.storage, storage)) return;
    v.restoreWriteMarkers(path, stale: false, pendingSync: true);
    workspace.queueCloudSync();
  }

  @override
  EnrichDecision? pendingEnrichDecision(String from, String to) =>
      _s._enrich.pendingEnrichDecision(from, to);

  @override
  void readPath(String path) => _s._reading.readPath(path);

  @override
  Future<void> rejectEnrich(
    String path,
    EnrichMention mention,
    NoteRef target,
  ) => _s._enrichAnswers.rejectEnrich(path, mention, target);

  @override
  Future<void> setRelevance(NoteRef note, String relevance) =>
      _s._setRelevance(note, relevance);

  @override
  Future<void> setTaskField(TaskRef task, String field, String value) =>
      _s._setTaskField(task, field, value);

  @override
  Future<void> setTaskStatus(TaskRef task, String nextStatus) =>
      _s._setTaskStatus(task, nextStatus);

  @override
  Future<void> shareGraphSvg(NoteGraph graph, Map<String, Offset> positions) =>
      _s._share.shareGraphSvg(graph, positions);

  @override
  Future<void> showProposalSheet(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context, [
    Future<bool> Function(ProposedEntity, String)? createProposal,
  ]) => _s._proposals.showProposalSheet(
    v,
    proposalData,
    entity,
    context,
    createProposal,
  );

  @override
  Future<bool> captureTimestamp() => _s._captureTimestamp();

  @override
  Future<String?> citationPath(ChunkCitation citation, VaultIndex ix) =>
      _s._search.citationPath(citation, ix);

  @override
  void Function()? get closeSearch => _s._closeSearch;

  @override
  set closeSearch(void Function()? value) => _s._closeSearch = value;

  @override
  Future<void> ensureSemanticController({bool refresh = false}) =>
      _s._ensureSemanticController(refresh: refresh);

  @override
  bool leaveSearch() => _s._leaveSearch();

  @override
  Surface get libraryTab => _s._libraryTab;

  @override
  void extensionDayShown() => _s._extensionDayShown();

  @override
  set openGeneration(int value) => _s._openGeneration = value;

  @override
  Future<void> openSearchNote(
    String path,
    int previousDestination, {
    required String query,
    required int offset,
  }) => _s._search.openSearchNote(
    path,
    previousDestination,
    query: query,
    offset: offset,
  );

  @override
  List<String> recentPaths() => _s._reading.recentPaths();

  @override
  Future<List<PkmsSearchResult>> searchNotes(
    String query, {
    String? tag,
    String? status,
  }) => workspace.searchNotes(query, tag: tag, status: status, someWords: true);

  @override
  Future<void> selectDestination(int destination, {Surface? tab}) =>
      _s._selectDestination(destination, tab: tab);

  @override
  SemanticSearchController? get semantic => _s._semantic;

  @override
  Future<void> showMoreMenu() => _s._showMoreMenu();

  @override
  Future<void> showToday() => _s._showToday();

  @override
  Future<void> checkLiveShare({bool quiet = false}) =>
      _s._shares.checkLiveShare(quiet: quiet);

  @override
  Future<void> dropVaultDatabase(VaultEntry entry) =>
      _s._dropVaultDatabase(entry);

  @override
  Future<void> saveLeftTakes() => _s._audio.saveLeftTakes();

  @override
  Future<bool> openVaultForCode(PairingCode code) =>
      _s._group.openVaultForCode(code);

  @override
  Future<void> showDevices({PairingCode? code}) =>
      _s._p2p.showDevices(code: code);

  @override
  Future<void> addBoxByCode() => _s._group.addBoxByCode();

  @override
  Future<void> openInvitation() => _s._shares.openSharedFile();

  @override
  Future<bool> showSyncSettings() => _s._sync.showSyncSettings();

  @override
  Future<void> startP2p({bool force = false, bool shown = false}) =>
      _s._p2p.startP2p(force: force, shown: shown);

  @override
  Future<void> leaveClosedVault(String id) => _s._p2p.leaveClosedVault(id);

  @override
  Future<void> syncClosedP2p() => _s._p2p.syncClosedP2p();

  @override
  void followSyncWhen(VaultRegistry registry) => _s._followSyncWhen(registry);

  @override
  bool get vaultOpening => _s._vaultOpening;

  @override
  void openBoard(Board board) => _s._openBoardScreen(context, board);

  @override
  void openBoardScreen(BuildContext context, Board board) =>
      _s._openBoardScreen(context, board);

  @override
  Future<bool> openGroupBytes(
    VaultRegistry registry,
    Uint8List bytes,
    GroupPeek peek, {
    VoidCallback? later,
  }) => _s._group.openGroupBytes(registry, bytes, peek, later: later);

  @override
  Future<void> openVault(VaultEntry entry, {String? trigger}) =>
      _s._vaults.openVault(entry, trigger: trigger);

  @override
  P2pService? get p2pService => _s._p2p.p2pService;

  @override
  Future<void> showGroup(GroupSpace space) => _s._group.showPeople();

  @override
  Future<void> showPeople() => _s._group.showPeople();

  @override
  Future<void> showVaultPage(VaultEntry entry) =>
      _s._vaultPage.showVaultPage(entry);

  @override
  Future<void> showAddPage(VaultEntry entry) => _s._vaultPage.add.show(entry);

  @override
  Future<void> showPerson(VaultEntry entry, String personId) =>
      _s._vaultPage.add.showPerson(entry, personId);

  @override
  Future<void> showDevicesFor(String vaultId) =>
      _s._p2p.showDevicesFor(vaultId);

  @override
  Future<void> forgetVault(VaultEntry entry, {bool asked = false}) =>
      _s._vaults.forgetVault(entry, asked: asked);

  @override
  Future<void> deleteVault(VaultEntry entry) => _s._vaults.deleteVault(entry);

  @override
  Future<void> moveVaultToAppStorage(VaultEntry entry) =>
      _s._vaults.moveVaultToAppStorage(entry);

  @override
  Future<void> endGroup(GroupSpace space, String me, VaultEntry box) =>
      _s._group.end(space, me, box);

  @override
  Future<void> sendGroupChanges(GroupSpace space, GroupFile file) =>
      _s._group.sendFile(space, file);

  @override
  Future<void> settleKeptCopy(GroupCopy copy) => _s._group.settleCopy(copy);

  @override
  ({SyncActions actions, Future<SyncOverview> Function() load}) syncPages(
    VaultRegistry registry,
  ) => _s._p2p.syncPages(registry);

  @override
  Future<void> lookGroupEnded() => _s._group.lookGroupEnded();

  @override
  Future<bool> removeVault(
    VaultEntry entry, {
    Future<void> Function()? onBack,
    bool quiet = false,
  }) => _s._vaults.removeVault(entry, onBack: onBack, quiet: quiet);

  @override
  Future<bool> leavePages(Set<String> pages) => _s._leavePages(pages);

  @override
  Future<int> giveVault(String vaultId, List<String> nodeIds) =>
      _s._p2p.giveVault(vaultId, nodeIds);

  @override
  Future<void> settleProjectMoves() => _s._projectVaults.settle();

  @override
  Future<List<String>> tellPeers(DateTime at, [String? vaultId]) =>
      _s._p2p.tellPeers(at, vaultId: vaultId);

  @override
  Future<void> stopP2p() => _s._p2p.stopP2p();

  @override
  Future<void> appendEnrichLedger(
    Vault v,
    String directory,
    String device,
    List<EnrichFeedback> events,
  ) => _s._enrichLedger.appendEnrichLedger(v, directory, device, events);

  @override
  Future<void> writeWaitingAnswers(Vault v, String device) =>
      _s._enrichLedger.writeWaitingAnswers(v, device);

  @override
  void forgetEnrichMemory({bool pages = false}) =>
      _s._enrich.forgetEnrichMemory(pages: pages);

  @override
  bool answersWait(Vault v) => _s._enrichLedger.answersWait(v);

  @override
  Future<EnrichMentions?> readMentions(Vault v, String path) =>
      _s._enrich.readMentions(v, path);

  @override
  Future<void> recordEnrichFeedback(
    EnrichMention mention,
    String entity, {
    required String path,
    required bool accepted,
    bool linked = false,
  }) => _s._enrich.recordEnrichFeedback(
    mention,
    entity,
    path: path,
    accepted: accepted,
    linked: linked,
  );

  @override
  Future<void> refreshEnrichDay(String path) =>
      _s._enrich.refreshEnrichDay(path);

  @override
  Future<bool> acceptEnrichLoan(String path, EnrichLoanOffer offer) =>
      _s._enrichAnswers.acceptEnrichLoan(path, offer);

  @override
  Future<void> rejectEnrichLoan(String path, EnrichLoanOffer offer) =>
      _s._enrichAnswers.rejectEnrichLoan(path, offer);

  @override
  Future<void> acceptEnrichMarker(String path, EnrichMarkerOffer offer) =>
      _s._enrichAnswers.acceptEnrichMarker(path, offer);

  @override
  Future<void> rejectEnrichMarker(String path, EnrichMarkerOffer offer) =>
      _s._enrichAnswers.rejectEnrichMarker(path, offer);

  @override
  Future<bool> rejectEnrichTag(String path, String tag) =>
      _s._enrichAnswers.rejectEnrichTag(path, tag);

  @override
  Future<bool> restoreEnrichTag(String path, String tag) =>
      _s._enrichAnswers.restoreEnrichTag(path, tag);

  @override
  Future<void> ignoreEnrich(String path, EnrichMention mention) =>
      _s._enrichAnswers.ignoreEnrich(path, mention);

  @override
  Future<void> createFromEnrich(String path, EnrichMention mention) =>
      _s._enrichAnswers.createFromEnrich(path, mention);

  @override
  Future<bool> createProposedPage(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    String type,
  ) => _s._proposals.createProposedPage(v, proposalData, entity, type);

  @override
  Future<bool> addProposalToPage(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context,
  ) => _s._proposals.addProposalToPage(v, proposalData, entity, context);

  @override
  Future<void> rejectProposedPage(Vault v, ProposedEntity entity) =>
      _s._proposals.rejectProposedPage(v, entity);

  @override
  bool get proposalAnswered => _s._proposals.proposalAnswered;

  @override
  Future<void> loadEnrichSkipped(Vault v) => _s._enrich.loadEnrichSkipped(v);

  @override
  Future<EnrichMemory> enrichMemory(Vault v, VaultIndex currentIndex) =>
      _s._enrich.enrichMemory(v, currentIndex);

  @override
  Future<Map<String, EnrichView>> applyEnrichmentPage(
    List<String> paths,
    EnrichMemory memory,
    VaultIndex currentIndex,
    int currentIndexRevision,
  ) => _s._enrich.applyEnrichmentPage(
    paths,
    memory,
    currentIndex,
    currentIndexRevision,
  );

  @override
  void pruneEnrichSkipped(Vault v, String path, EnrichView view) =>
      _s._enrich.pruneEnrichSkipped(v, path, view);

  @override
  Set<String> skippedLines(String path) => _s._enrich.skippedLines(path);

  @override
  void skipLine(Vault v, String path, String key) =>
      _s._enrich.skipLine(v, path, key);
}
