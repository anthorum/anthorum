part of '../app_mobile.dart';

/// The home screen as its flows see it: one class behind the small interface
/// each of them names.
class _HomeHost
    implements
        HomeHost,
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
        AddToNoteHost {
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
  bool get dirty => _s.dirty;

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
  Future<List<NoteRef>?> pagedPickerNotes({String? kind}) =>
      _s._magic.pagedPickerNotes(kind: kind);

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
  Future<void> showProcessing() => _s._showProcessing();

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
  List<
    ({
      Board? board,
      int destination,
      KnowledgeView? knowledge,
      Surface libraryTab,
      String mode,
      String? note,
      String? searchQuery,
    })
  >
  get backViews => _s._backViews;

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
  bool get enrichAutoWrite => _s._enrichAutoWrite;

  @override
  Future<void> refreshArticleJobs() => _s._refreshArticleJobs();

  @override
  AnthorumEditingController get richController => _s.richController;

  @override
  void showProcessingQueued() => _s._showProcessingQueued();

  @override
  String? get webSaver => _s._webSaver;

  @override
  void showPageQueued() => _s._showPageQueued();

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
  Future<String> newBookPath(Vault opened, HighlightedBook book) =>
      _s._highlights.newBookPath(opened, book);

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
  Future<void> openPackVault(ModulePack pack) => _s._openPackVault(pack);

  @override
  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry) =>
      _s._databaseForVault(entry);

  @override
  Future<void> askKeepSyncingOnce() => _s._p2p.askKeepSyncingOnce();

  @override
  Future<String?> existingBackup(String? location) =>
      _s._magic.existingBackup(location);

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
  bool get bookImportOn => _s._bookImport.bookImportOn;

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
  Future<void> importHighlights() => _s._highlights.importHighlights();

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
  }) => _s._showKnowledge(initialView: initialView, initialQuery: initialQuery);

  @override
  Future<void> showModules({void Function()? onChosen}) =>
      _s._modules.showModules(onChosen: onChosen);

  @override
  Future<void> showSemanticSearch() => _s._showSemanticSearch();

  @override
  Future<void> showShares() => _s._showShares();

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
  Future<void> insertAttachment() => _s._addToNote.insertAttachment();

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
  Future<void>? get assetLoadFuture => _s._assetLoadFuture;

  @override
  int get assetRevision => _s._assetRevision;

  @override
  AtlasState get atlas => _s._atlas;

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
  void trackSave(
    String label,
    String path,
    Future<void> work, {
    void Function()? retry,
  }) => _s._audio.trackSave(label, path, work, retry: retry);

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
}
