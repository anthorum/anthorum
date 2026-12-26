import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        aiSettingsPieceFrom,
        buildAiSettingsPack,
        InstalledModule,
        RegistryEntry;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_core/validation.dart';
import 'package:anthorum_core/values.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../ai/ai_settings.dart';
import '../anthorum_home.dart';
import '../audio/processing_policy.dart';
import '../battery_mode.dart';
import '../controlled_editor.dart';
import '../database/anthorum_database.dart';
import '../desktop_updater.dart' as updater;
import '../ds/app_sheet.dart';
import '../ds/constants.dart';
import '../ds/snack.dart';
import '../knowledge_screen.dart';
import '../models.dart';
import '../nextcloud_sync.dart';
import '../pdf/paper_link.dart';
import '../pdf/pdf_reader_screen.dart';
import '../platform_file_actions.dart';
import '../retrieval/hybrid_search.dart';
import '../scanner.dart';
import '../screenshots_ocr.dart';
import '../sync_status.dart';
import '../table/csv_row_counts.dart';
import '../table/table_entry.dart';
import '../task_scheduler.dart';
import '../vault.dart';
import '../vault_registry.dart';
import '../widgets/ai_setup_share_sheet.dart';
import '../widgets/audio_note_screen.dart' show AudioTab;
import '../widgets/audio_sheets.dart';
import '../widgets/settings/settings_catalog.dart';
import 'home_flow.dart';

/// What [SettingsFlow] needs from the home screen besides [HomeHost].
abstract interface class SettingsHost implements HomeHost {
  VaultEntry? get activeRegistryEntry;

  bool get androidSelfUpdatable;

  Map<String, Future<void>> get attachTasks;

  BatteryMode? get batteryMode;

  bool get bookImportOn;

  Future<void> checkForUpdates({required bool silent});

  Future<bool> convertPdfFile(
    NoteRef paper,
    PdfDocument document, {
    required void Function() closeReader,
  });

  CsvRowCounts get csvRowCounts;

  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry);

  int get destinationGeneration;

  set destinationGeneration(int value);

  void enterView(String next);

  Future<void> exportCalendar();

  Future<void> importBookFile();

  Future<void> importHighlights();

  Future<void> importVaultFolder();

  Future<void> installRegistryPack(RegistryEntry entry);

  void loadSource(String source);

  Directory? get localVaultDirectory;

  Future<void> migrateNamespaces({String? noteId});

  void Function(ThemeMode)? get onThemeModeChanged;

  Future<void> openAudioAsset(
    String assetPath, {
    AudioTab? tab,
    bool open,
    bool shared,
    String? sourceApp,
  });

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  int get pairedDeviceCount;

  int get primaryDestination;

  set primaryDestination(int value);

  void processingJobWritten(Vault currentVault, String path);

  void queueAutosave();

  Future<void> rebuildIndex({bool force});

  Future<void> relinkVault();

  void rememberView({
    KnowledgeView? knowledge,
    String? searchQuery,
    bool today,
    String? page,
  });

  Set<String> get reservedTaskIds;

  Future<void> runBulkRewrite({
    required String title,
    required String confirmLabel,
    required String pastTense,
    required String nothingToDo,
    required String Function(String) transform,
  });

  Future<bool> shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  });

  Future<void> showKnowledge({KnowledgeView initialView, String? initialQuery});

  Future<void> showModules({void Function()? onChosen});

  Future<void> showProcessing();

  Future<void> showSemanticSearch();

  Future<void> showShares();

  Future<void> showSyncDashboard();

  Future<void> showSyncOverview();

  void showVaults({void Function()? onAction});

  Future<void> syncNow({String trigger, bool prompt});

  TaskScheduler get taskScheduler;

  ThemeMode get themeMode;

  Future<void> updateModule(InstalledModule module);
}

/// Settings, search over notes and the files a page opens.
class SettingsFlow extends HomeFlow<SettingsHost> {
  SettingsFlow(super.home);

  /// One-off maintenance action: folds the legacy `properties["type"]`
  /// entity classifier into `kind` across every note in the vault (see
  /// [migrateEntityTypeToKind]). Safe to run multiple times.
  Future<void> _migrateEntityTypes() => home.runBulkRewrite(
    title: 'Update old kinds',
    confirmLabel: 'Update',
    pastTense: 'Updated',
    nothingToDo: 'All kinds are up to date',
    transform: migrateEntityTypeToKind,
  );

  /// One-off maintenance: drops the *empty* org-mode drawers and trailing
  /// empty blocks that Logseq exports carry into a note (see
  /// [stripLogseqNoise]). A drawer holding CLOCK: records is left alone — those
  /// are the user's time tracking, and this rewrites in bulk. The converter
  /// strips these now, but a re-import cannot repair the notes already on disk
  /// — the wizard skips a source whose SHA is unchanged. Safe to run more than
  /// once.
  Future<void> _stripImportNoise() => home.runBulkRewrite(
    title: 'Clean up imported pages',
    confirmLabel: 'Clean up',
    pastTense: 'Cleaned',
    nothingToDo: 'No imported pages needed cleaning',
    transform: stripLogseqNoise,
  );

  void _insertTypstSnippet(String snippet) {
    final source = currentSource();
    home.loadSource('${source.trimRight()}\n\n$snippet\n');
    home.enterView('source');
    home.queueAutosave();
  }

  /// Leaves Settings entirely (home and any group page) before an action
  /// that opens something else; one pop only closed the top page.
  void _closeSettings(BuildContext context) => Navigator.of(context).popUntil(
    (route) => !(route.settings.name?.startsWith(kSettingsRoute) ?? false),
  );

  Future<List<PkmsSearchResult>> searchNotes(
    VaultIndex fallbackIndex,
    String query, {
    String? tag,
    String? status,
  }) async {
    final recent = workspace.recentWrites.search(
      query,
      tag: tag,
      status: status,
    );
    final activeEntry = workspace.entry;
    Future<List<PkmsSearchResult>>? workerResults;
    if (activeEntry != null) {
      try {
        final db = await home.databaseForVault(activeEntry);
        if (db != null && await db.nodeProjectionComplete()) {
          // SQLite FTS and the worker's index answer side by side.
          workerResults = workspace.searchNotes(
            query,
            tag: tag,
            status: status,
          );
          final ids = await db.searchNodeIds(query);
          final byId = {for (final note in fallbackIndex.notes) note.id: note};
          final pathsById = await db.nodePathsForIds(ids);
          return [
            ...mergeKeywordResults(
              [
                for (var i = 0; i < ids.length; i++)
                  if ((byId[ids[i]] ??
                          fallbackIndex.notesByPath[pathsById[ids[i]]])
                      case final NoteRef note)
                    if ((tag == null || note.tags.contains(tag)) &&
                        (status == null || note.properties['status'] == status))
                      PkmsSearchResult(
                        id: note.id,
                        path: note.path,
                        title: note.title,
                        kind: note.kind,
                        tags: note.tags,
                        score: ids.length - i,
                      ),
              ],
              // A worker that failed costs its half, not what SQLite found.
              ids.isEmpty
                  ? await workerResults
                  : await workerResults.onError((_, _) => const []),
              recent: recent,
              query: query,
            ),
          ];
        }
      } catch (_) {
        // The derived index is optional; preserve the existing search path.
      }
    }
    return [
      ...mergeKeywordResults(
        const [],
        await (workerResults ??
            workspace.searchNotes(query, tag: tag, status: status)),
        recent: recent,
        query: query,
      ),
    ];
  }

  void showSettings() {
    final initialStorageHealth = vault == null
        ? false
        : workspace.storageHealthy;
    final storageHealth = initialStorageHealth == null
        ? workspace.probeStorage()
        : Future.value(initialStorageHealth);
    final registry = vaultRegistry;
    final activeLocation = vaultEntryLocation(home.activeRegistryEntry);
    final openError = workspace.status.startsWith('Open failed:');
    final vaultPath = openError
        ? [activeLocation, workspace.status].whereType<String>().join('\n')
        : activeLocation ?? workspace.status;
    // The folder for programs; [vaultPath] is text for the person.
    String vaultFolder() =>
        home.localVaultDirectory?.path ??
        (throw StateError('The vault is not open in a folder'));

    Navigator.of(context)
        .push<void>(
          MaterialPageRoute(
            settings: const RouteSettings(name: kSettingsRoute),
            builder: (context) => FutureBuilder<bool>(
              future: storageHealth,
              initialData: initialStorageHealth,
              builder: (context, snapshot) {
                final healthy = snapshot.data;
                final syncStatusSubtitle = healthy == null
                    ? 'Checking folder access…'
                    : syncStatusTitle(
                        syncStatusKind(
                          vaultOpen: vault != null,
                          storageHealthy: healthy,
                          cloudConfigured: workspace.cloud?.isReady ?? false,
                          desktopManaged:
                              home.localVaultDirectory != null &&
                              isNextcloudManagedVault(
                                home.localVaultDirectory!,
                              ),
                          syncing: workspace.syncing,
                          error: workspace.syncError,
                          conflicts: workspace.syncConflicts.length,
                          result: workspace.lastSync,
                          pairedDevices: home.pairedDeviceCount,
                        ),
                        conflicts: workspace.syncConflicts.length,
                      );
                return SettingsSheet(
                  entries: settingsSearchEntries,
                  workspace: workspace,
                  onOpenPath: (path) {
                    // Open the note in front, not behind the Settings pages.
                    _closeSettings(context);
                    unawaited(openPath(path));
                  },
                  onOpenProcessing: () => unawaited(home.showProcessing()),
                  storage: vault?.storage,
                  calendarSettings: workspace.calendarSettings,
                  onConfigureCalendars: workspace.configureCalendars,
                  onExportCalendar: vault == null || index == null
                      ? null
                      : home.exportCalendar,
                  vaultPath: vaultPath,
                  syncStatusSubtitle: syncStatusSubtitle,
                  vaultCount: registry?.entries.length ?? 0,
                  readAi: vault == null
                      ? null
                      : () => readAiSettings(vault!.storage),
                  writeAi: vault == null
                      ? null
                      : (settings) async {
                          await writeAiSettings(
                            vault!.storage,
                            settings,
                            device: registry?.deviceId,
                            deviceName: aiDeviceName(),
                          );
                          unawaited(home.syncNow(prompt: false));
                        },
                  readWorkers: vault == null
                      ? null
                      : () => readWorkers(vault!.storage),
                  onShareAiSetup: vault == null
                      ? null
                      : () => unawaited(_shareAiSetup(context)),
                  audioPolicyRead: vault == null
                      ? null
                      : () => readAudioPolicy(vault!.storage),
                  audioPolicyWrite: vault == null
                      ? null
                      : (policy) async {
                          await writeAudioPolicy(vault!.storage, policy);
                          unawaited(home.syncNow(prompt: false));
                        },
                  onProcessAudio: vault == null
                      ? null
                      : () async {
                          final currentVault = vault!;
                          await requestProcessNow(currentVault.storage);
                          home.processingJobWritten(
                            currentVault,
                            processNowPath,
                          );
                          unawaited(home.syncNow(prompt: false));
                        },
                  screenshotsMode: registry?.screenshotsMode ?? 'off',
                  screenshotsTime: registry?.screenshotsTime ?? '03:00',
                  readScreenshotsStatus: () async => vault!.storage.readText(
                    '_system/screenshots/status.json',
                  ),
                  onConfigureScreenshots: (mode, time) async {
                    // The wanted mode syncs in ai.json, so any device can set it;
                    // the Mac applies it to its LaunchAgents.
                    final storage = vault!.storage;
                    final ai = await readAiSettings(storage);
                    await writeAiSettings(
                      storage,
                      ai.copyWith(
                        screenshots: ai.screenshots.copyWith(
                          mode: mode,
                          time: time,
                        ),
                      ),
                      device: registry?.deviceId,
                      deviceName: aiDeviceName(),
                    );
                    if (Platform.isMacOS) {
                      await configureScreenshotsOcr(
                        vaultFolder(),
                        mode,
                        time,
                        scriptsDir: registry?.screenshotsFolder,
                      );
                      await registry?.setScreenshotsOcr(mode, time);
                    } else {
                      unawaited(home.syncNow(prompt: false));
                    }
                  },
                  readScreenshotsWanted: () async {
                    final task = (await readAiSettings(
                      vault!.storage,
                    )).screenshots;
                    final mode = task.mode;
                    return mode == null ? null : (mode, task.time ?? '03:00');
                  },
                  sendScreenshots: registry?.sendScreenshots,
                  onSendScreenshotsChanged:
                      registry == null || Platform.isAndroid || Platform.isIOS
                      ? null
                      : (on) => registry.setSendScreenshots(
                          on,
                          from: DateTime.now(),
                        ),
                  screenshotsFolder: Platform.isMacOS
                      ? registry?.screenshotsFolder
                      : null,
                  onScreenshotsFolderChanged: !Platform.isMacOS
                      ? null
                      : (folder) async {
                          await registry?.setScreenshotsFolder(folder);
                          // Reinstall the agents so they run from the new folder.
                          await configureScreenshotsOcr(
                            vaultFolder(),
                            registry?.screenshotsMode ?? 'off',
                            registry?.screenshotsTime ?? '03:00',
                            scriptsDir: folder,
                          );
                          if (mounted) rebuild(() {});
                        },
                  onProcessScreenshots: () async {
                    if (Platform.isMacOS) {
                      await runScreenshotsBackfill(
                        vaultFolder(),
                        scriptsDir: registry?.screenshotsFolder,
                      );
                    } else {
                      await requestScreenshotsRun(vault!.storage);
                      unawaited(home.syncNow(prompt: false));
                    }
                  },
                  pdfPaper: registry?.pdfPaper ?? 'a4',
                  onPdfPaperChanged: (paper) {
                    unawaited(registry?.setPdfPaper(paper) ?? Future.value());
                  },
                  batteryMode: home.batteryMode,
                  onBatteryModeChanged: (setting) {
                    unawaited(
                      registry?.setBatteryMode(setting.name) ?? Future.value(),
                    );
                  },
                  themeMode: home.themeMode,
                  onThemeModeChanged: (mode) {
                    home.onThemeModeChanged?.call(mode);
                    unawaited(
                      registry?.setThemeMode(themeModeName(mode)) ??
                          Future.value(),
                    );
                  },
                  onManageVaults: () => home.showVaults(
                    onAction: () {
                      if (context.mounted) _closeSettings(context);
                    },
                  ),
                  onNextcloud: () {
                    _closeSettings(context);
                    unawaited(home.showSyncDashboard());
                  },
                  onDevices: () {
                    _closeSettings(context);
                    unawaited(home.showSyncOverview());
                  },
                  onShares: () {
                    _closeSettings(context);
                    unawaited(home.showShares());
                  },
                  folderLock: AnthorumHome.active,
                  onEnableReminders: () async {
                    await home.taskScheduler.requestPermission();
                    await home.taskScheduler.reconcile(
                      index?.tasks ?? const [],
                    );
                    if (context.mounted) {
                      showSnack(context, 'Task reminders enabled');
                    }
                  },
                  onMigrateEntityTypes: () async {
                    _closeSettings(context);
                    await _migrateEntityTypes();
                  },
                  onMigrateNamespaces: () async {
                    _closeSettings(context);
                    await home.migrateNamespaces();
                  },
                  onStripImportNoise: () async {
                    _closeSettings(context);
                    await _stripImportNoise();
                  },
                  onImportVault: () async {
                    _closeSettings(context);
                    await home.importVaultFolder();
                  },
                  onUpdateModule: (module) async {
                    _closeSettings(context);
                    await home.updateModule(module);
                  },
                  onInstallPack: (entry) async {
                    _closeSettings(context);
                    await home.installRegistryPack(entry);
                  },
                  onImportBook: () async {
                    _closeSettings(context);
                    await home.importBookFile();
                  },
                  onImportHighlights: () async {
                    _closeSettings(context);
                    await home.importHighlights();
                  },
                  // Sheets open over Settings, so Back returns there instead
                  // of dropping the whole Settings stack (AU.3).
                  onInstallModule: () async {
                    await home.showModules(
                      onChosen: () {
                        if (context.mounted) _closeSettings(context);
                      },
                    );
                  },
                  onProblems: () {
                    _closeSettings(context);
                    unawaited(
                      home.showKnowledge(initialView: KnowledgeView.problems),
                    );
                  },
                  onRebuildIndex: () {
                    _closeSettings(context);
                    unawaited(home.rebuildIndex(force: true));
                  },
                  onRelinkVault: () {
                    _closeSettings(context);
                    unawaited(home.relinkVault());
                  },
                  onSemanticSearch: () => unawaited(home.showSemanticSearch()),
                  // Insert formatting adds snippets into the open note, so it
                  // opens over the editor, not over Settings.
                  onTypstHelp: () {
                    _closeSettings(context);
                    unawaited(showTypstHelp());
                  },
                  onCheckForUpdates:
                      Platform.isMacOS ||
                          updater.windowsSelfUpdatable() ||
                          home.androidSelfUpdatable
                      ? () {
                          _closeSettings(context);
                          unawaited(home.checkForUpdates(silent: false));
                        }
                      : null,
                  autoUpdate: registry?.autoUpdate ?? true,
                  onAutoUpdateChanged: home.androidSelfUpdatable
                      ? (enabled) => unawaited(
                          registry?.setAutoUpdate(enabled) ?? Future.value(),
                        )
                      : null,
                );
              },
            ),
          ),
        )
        .then((_) {
          if (mounted) rebuild(() {});
        });
  }

  Future<void> showTypstHelp({String? error}) async {
    if (!mounted) return;
    if (typstEngineMissing(error ?? '') case final missing?) {
      // in place of a stale "Building PDF…", not queued behind it
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      showSnack(context, missing);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          error == null ? 'Insert formatting' : 'Explain Typst error',
        ),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (error != null) ...[
                  SelectableText(error),
                  if (deterministicTypstFix(error, currentSource())
                      case final fix?)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: kSpace8),
                      child: Text(fix),
                    ),
                ],
                Wrap(
                  spacing: kSpace8,
                  children: [
                    for (final entry in {
                      'Heading': '= Heading',
                      'Page link': '#$helperName.ref-note("note-id")[Title]',
                      'Tag': '#$helperName.tag("topic")',
                      'Date': '#$helperName.date-ref("2026-07-05")[5 July]',
                      'Task': 'Task',
                    }.entries)
                      ActionChip(
                        label: Text(entry.key),
                        onPressed: () async {
                          final opened = vault;
                          if (opened == null) return;
                          final snippet = entry.key == 'Task'
                              ? taskSnippet(
                                  id: await opened.nextTaskId(
                                    'Task',
                                    reserved: home.reservedTaskIds,
                                  ),
                                  text: 'Task',
                                )
                              : entry.value;
                          if (!context.mounted || !identical(vault, opened)) {
                            return;
                          }
                          if (entry.key == 'Task') {
                            home.reservedTaskIds.add(taskField(snippet, 'id')!);
                          }
                          Navigator.pop(context);
                          _insertTypstSnippet(snippet);
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// Opens a vault file. A PDF opens with its paper page, so highlights
  /// save there; [asPaper] false (a built project PDF) opens it read-only.
  Future<void> openAttachment(
    String path, {
    Passage? initialPassage,
    bool asPaper = true,
    bool createPaper = false,
  }) async {
    final v = vault;
    if (v == null || !isSafeVaultPath(path)) return;
    try {
      await home.attachTasks[path];
      if (path.toLowerCase().endsWith('.csv')) {
        if (!context.mounted || vault != v) return;
        if (await openTableForAttachment(
          context,
          v.storage,
          path,
          onClosed: () => home.csvRowCounts.refresh(path),
        )) {
          return;
        }
      }
      if (path.toLowerCase().endsWith('.pdf')) {
        final entry = workspace.entry;
        final bytes = await v.storage.readBytes(path);
        final db = entry == null ? null : await home.databaseForVault(entry);
        if (!context.mounted || vault != v) return;
        Future<void> readOnly() => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                PdfReaderScreen(bytes: bytes, path: path, database: null),
          ),
        );
        if (!asPaper) return await readOnly();
        var paperPages = paperPagesForPdf(
          index ?? const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          path,
        );
        NoteRef? paper;
        if (paperPages.isEmpty) {
          final create = createPaper
              ? true
              : await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Create a paper page for this PDF?'),
                    content: Text(
                      path
                          .split('/')
                          .last
                          .replaceFirst(RegExp(r'\.[^.]*$'), ''),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Just read'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Create'),
                      ),
                    ],
                  ),
                );
          if (!context.mounted || create == null || vault != v) return;
          if (!create) return await readOnly();
          final title = path
              .split('/')
              .last
              .replaceFirst(RegExp(r'\.[^.]*$'), '');
          final paperPath = await workspace.createPage(
            title,
            kind: 'paper',
            exclusive: true,
          );
          final attached = await workspace.mutateNote(
            paperPath,
            (source) =>
                '${source.trimRight()}\n\n#$helperName.attachment(${typstString('/$path')}, kind: "file")[PDF]\n',
          );
          if (!attached) {
            throw StateError('Could not attach PDF to its paper page');
          }
          final source = await v.storage.readText(paperPath);
          paper = scanNote(paperPath, source);
        } else if (paperPages.length == 1) {
          paper = paperPages.single;
        } else {
          paper = await showDialog<NoteRef>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Choose a paper page'),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final candidate in paperPages)
                      ListTile(
                        title: Text(candidate.title),
                        onTap: () => Navigator.pop(context, candidate),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          );
          if (!context.mounted || paper == null || vault != v) return;
          final primaryPath = path.replaceFirst(RegExp(r'^/+'), '');
          if (!await workspace.mutateNote(
            paper.path,
            (source) => replaceNoteProperty(source, 'pdf-primary', primaryPath),
          )) {
            throw StateError('Could not choose the primary paper page');
          }
        }
        final selectedPaper = paper;
        final paperSource = await v.storage.readText(selectedPaper.path);
        final passages = parsePassages(paperSource);
        late final MaterialPageRoute<void> readerRoute;
        Future<void> createNoteFromPassage(Passage passage) async {
          final title = passageNoteTitle(
            selectedPaper.properties['citekey'] as String? ??
                selectedPaper.title,
            passage,
          );
          final notePath = await workspace.createPage(title);
          final ref =
              '#$helperName.ref-note(${typstString(selectedPaper.id)})[${escapeMarkup(selectedPaper.title)}, p. ${passage.page}]';
          final body = '$ref\n\n#quote[${escapeMarkup(passage.quote)}]';
          await workspace.mutateNote(
            notePath,
            (source) => '${source.trimRight()}\n\n$body\n',
          );
          if (!context.mounted) return;
          // Close the reader so the new note is what the reader sees next.
          if (readerRoute.isActive) {
            Navigator.of(context).removeRoute(readerRoute);
          }
          await openPath(notePath);
        }

        if (!context.mounted) return;
        readerRoute = MaterialPageRoute(
          builder: (_) => PdfReaderScreen(
            bytes: bytes,
            path: path,
            database: db,
            passages: passages,
            passageIdStem:
                selectedPaper.properties['citekey'] as String? ??
                selectedPaper.path
                    .split('/')
                    .last
                    .replaceFirst(RegExp(r'\.typ$'), ''),
            initialPassage: initialPassage,
            onSavePassage: (passage) => workspace.mutateNote(
              selectedPaper.path,
              (source) => appendPassage(source, passage),
            ),
            onCommentPassage: (id, comment) => workspace.mutateNote(
              selectedPaper.path,
              (source) => setPassageComment(source, id, comment),
            ),
            onNewNoteFromPassage: (passage) => createNoteFromPassage(passage),
            // Pages of this PDF are listed on the paper page already.
            onConvert:
                !home.bookImportOn ||
                    paperSource.contains(typstString('${selectedPaper.id}-001'))
                ? null
                : (document) => home.convertPdfFile(
                    selectedPaper,
                    document,
                    closeReader: () {
                      if (readerRoute.isActive) {
                        Navigator.of(context).removeRoute(readerRoute);
                      }
                    },
                  ),
            convertDeclined: selectedPaper.properties['convert'] == 'no',
            onDeclineConvert: () => unawaited(
              workspace.mutateNote(
                selectedPaper.path,
                (source) => replaceNoteProperty(source, 'convert', 'no'),
              ),
            ),
          ),
        );
        await Navigator.of(context).push<void>(readerRoute);
      } else if (isAudioPath(path)) {
        await home.openAudioAsset(path);
      } else {
        await openPlatformFile(
          v.storage,
          path,
          localRoot: home.localVaultDirectory,
        );
      }
    } catch (error, stack) {
      failed('open the file', error, stack);
    }
  }

  Future<String?> citationPath(ChunkCitation citation, VaultIndex ix) async {
    final entry = workspace.entry;
    final db = entry == null ? null : await home.databaseForVault(entry);
    final pathsById = db == null
        ? const <String, String>{}
        : await db.nodePathsForIds([citation.sourceId]);
    final locatorsById = db == null
        ? const <String, String>{}
        : await db.sourceLocatorsForIds([citation.sourceId]);
    return resolveCitationPath(
      sourceId: citation.sourceId,
      sourceLocator: citation.sourceLocator,
      sourceTitle: citation.sourceTitle,
      pathsById: pathsById,
      locatorsById: locatorsById,
      titlesByPath: {for (final note in ix.notes) note.path: note.title},
    );
  }

  Future<void> openSearchNote(
    String path,
    int previousDestination, {
    required String query,
    required int offset,
  }) async {
    final selection = ++home.destinationGeneration;
    Navigator.of(context).pop();
    rebuild(() => home.primaryDestination = previousDestination);
    await workspace.materializeEvent(path);
    if (!mounted || selection != home.destinationGeneration) return;
    if (await home.openNote(
          path,
          rememberView: false,
          searchQuery: query,
          searchOffset: offset,
        ) &&
        mounted) {
      home.rememberView(knowledge: KnowledgeView.search);
      rebuild(() {});
    }
  }

  /// Settings > AI > Share as setup: cuts the chosen servers and tasks into
  /// an AI setup pack and hands it to the share sheet or a save dialog
  /// (decision 0059). Keys stay on this device.
  Future<void> _shareAiSetup(BuildContext sheetContext) async {
    final v = vault;
    if (v == null) return;
    final all = await readAiSettingsToShare(v.storage);
    final full = aiSettingsPieceFrom(all);
    final servers = [
      for (final c in (full['connections'] as List?) ?? const [])
        if (c is Map)
          (
            c['id'] as String,
            (c['label'] as String?) ?? '',
            Uri.tryParse('${c['url']}')?.host ?? '',
          ),
    ];
    final tasks = [
      for (final task in aiSetupTaskNames.keys)
        if ((full['tasks'] as Map?)?.containsKey(task) ?? false) task,
    ];
    if (!sheetContext.mounted) return;
    if (servers.isEmpty && tasks.isEmpty) {
      showSnack(sheetContext, 'Nothing to share yet: add a server first');
      return;
    }
    final choice = await showAppSheet<AiSetupChoice>(
      sheetContext,
      isScrollControlled: true,
      builder: (_) => AiSetupShareSheet(
        servers: servers,
        tasks: tasks,
        initialName: 'AI setup from ${aiDeviceName()}',
      ),
    );
    if (choice == null || !mounted) return;
    final piece = aiSettingsPieceFrom(
      all,
      connections: choice.connections,
      tasks: choice.tasks,
    );
    final bytes = buildAiSettingsPack(
      id: 'ai-${slugify(choice.name, max: 61, fallback: 'setup')}',
      name: choice.name,
      piece: piece,
    );
    await home.shareFileBytes(
      choice.name,
      bytes,
      extension: 'anthorumpack',
      mimeType: 'application/zip',
    );
  }
}
