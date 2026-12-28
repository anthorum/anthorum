import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        aiSettingsPieceFrom,
        buildAiSettingsPack,
        InstalledModule,
        RegistryEntry;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/values.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_settings.dart';
import 'package:anthorum_ui/anthorum_home.dart';
import '../audio/processing_policy.dart';
import '../battery_mode.dart';
import '../controlled_editor.dart';
import '../desktop_updater.dart' as updater;
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart' show kOpenFailed;
import '../knowledge_screen.dart';
import '../widgets/recently_deleted_page.dart';
import '../nextcloud_sync.dart';
import '../scanner.dart';
import '../screenshots_ocr.dart';
import '../sync_status.dart';
import '../task_scheduler.dart';
import '../vault.dart';
import '../vault_registry.dart';
import '../widgets/ai_setup_share_sheet.dart';
import '../widgets/settings/settings_catalog.dart';
import 'home_flow.dart';

/// What [SettingsFlow] needs from the home screen besides [HomeHost].
abstract interface class SettingsHost implements HomeHost {
  VaultEntry? get activeRegistryEntry;

  bool get androidSelfUpdatable;

  BatteryMode? get batteryMode;

  Future<void> checkForUpdates({required bool silent});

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

  int get pairedDeviceCount;

  void processingJobWritten(Vault currentVault, String path);

  void queueAutosave();

  Future<void> rebuildIndex({bool force});

  Future<void> relinkVault();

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

  Future<void> showHelp();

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

/// Settings, and the help for a Typst error.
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

  /// [open] is the title of the page to show at once, such as `Sync`.
  void showSettings({String? open}) {
    final initialStorageHealth = vault == null
        ? false
        : workspace.storageHealthy;
    final storageHealth = initialStorageHealth == null
        ? workspace.probeStorage()
        : Future.value(initialStorageHealth);
    final registry = vaultRegistry;
    final activeLocation = vaultEntryLocation(home.activeRegistryEntry);
    final openError = workspace.status.startsWith('$kOpenFailed:');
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
                  openPage: open,
                  workspace: workspace,
                  onOpenPath: (path) {
                    // Open the note in front, not behind the Settings pages.
                    _closeSettings(context);
                    unawaited(openPath(path));
                  },
                  onOpenProcessing: () => unawaited(home.showProcessing()),
                  storage: vault?.storage,
                  calendarSettings: () => workspace.calendarSettings,
                  onConfigureCalendars: workspace.configureCalendars,
                  onExportCalendar: vault == null || index == null
                      ? null
                      : home.exportCalendar,
                  vaultPath: vaultPath,
                  syncStatusSubtitle: syncStatusSubtitle,
                  vaultCount: registry?.entries.length ?? 0,
                  readAi: switch (vault) {
                    null => null,
                    final opened => () => readAiSettings(opened.storage),
                  },
                  writeAi: switch (vault) {
                    null => null,
                    // The vault the page was opened for, also when it is left.
                    final opened => (settings) async {
                      await writeAiSettings(
                        opened.storage,
                        settings,
                        device: registry?.deviceId,
                        deviceName: aiDeviceName(),
                      );
                      unawaited(home.syncNow(prompt: false));
                    },
                  },
                  readWorkers: vault == null
                      ? null
                      : () => readWorkers(vault!.storage),
                  onShareAiSetup: vault == null
                      ? null
                      : () => unawaited(
                          guarded(
                            context,
                            'share the AI setup',
                            () => _shareAiSetup(context),
                          ),
                        ),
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
                  readScreenshotsStatus: vault == null
                      ? null
                      : () async => vault!.storage.readText(
                          '_system/screenshots/status.json',
                        ),
                  onConfigureScreenshots: vault == null
                      ? null
                      : (mode, time) async {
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
                  readScreenshotsWanted: vault == null
                      ? null
                      : () async {
                          final task = (await readAiSettings(
                            vault!.storage,
                          )).screenshots;
                          final mode = task.mode;
                          return mode == null
                              ? null
                              : (mode, task.time ?? '03:00');
                        },
                  sendScreenshots: () => registry?.sendScreenshots,
                  onSendScreenshotsChanged:
                      registry == null || Platform.isAndroid || Platform.isIOS
                      ? null
                      : (on) => registry.setSendScreenshots(
                          on,
                          from: DateTime.now(),
                        ),
                  screenshotsFolder: () =>
                      Platform.isMacOS ? registry?.screenshotsFolder : null,
                  onScreenshotsFolderChanged: !Platform.isMacOS || vault == null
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
                  onProcessScreenshots: vault == null
                      ? null
                      : () async {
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
                  pdfPaper: () => registry?.pdfPaper ?? 'a4',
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
                  onEnableReminders: () =>
                      guarded(context, 'turn the task reminders on', () async {
                        final said = await home.taskScheduler.enableReminders(
                          index?.tasks ?? const [],
                        );
                        if (context.mounted) showSnack(context, said);
                        return true;
                      }),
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
                  onRecentlyDeleted: registry == null
                      ? null
                      : () => showRecentlyDeleted(context, registry, workspace),
                  recentlyDeletedCount: registry == null
                      ? null
                      : () => recentlyDeletedCount(registry, vault),
                  // Insert formatting adds snippets into the open note, so it
                  // opens over the editor, not over Settings.
                  onTypstHelp: () {
                    _closeSettings(context);
                    unawaited(showTypstHelp());
                  },
                  onHelp: () {
                    _closeSettings(context);
                    unawaited(home.showHelp());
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
                  autoUpdate: () => registry?.autoUpdate ?? true,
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
    if (plainTypstError(error ?? '') case final plain?) {
      // in place of a stale "Building PDF…", not queued behind it
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      showSnack(context, plain);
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
