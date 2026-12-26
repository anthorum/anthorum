part of '../app_mobile.dart';

/// The home screen as its flows see it: one class behind the small interface
/// each of them names.
class _HomeHost
    implements HomeHost, AudioHost, MarkdownImportHost, RepoMapHost {
  _HomeHost(this._s) : context = _s.context;

  final _HomeScreenState _s;

  @override
  final BuildContext context;

  @override
  bool get mounted => _s.mounted;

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
  void applyMagic(MagicRequest request) => _s._applyMagic(request);

  @override
  Map<String, Future<void>> get attachTasks => _s._attachTasks;

  @override
  Future<Uint8List> compilePdf({
    required String source,
    required Map<String, Uint8List> files,
    String paper = 'a4',
  }) => _s._compilePdf(source: source, files: files, paper: paper);

  @override
  Future<void> deletePage(NoteRef ref) => _s._deletePage(ref);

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
      _s._pagedPickerNotes(kind: kind);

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
  }) =>
      _s._shareFileBytes(name, bytes, extension: extension, mimeType: mimeType);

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
}
