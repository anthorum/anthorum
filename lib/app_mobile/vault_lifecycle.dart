import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        adoptLegacyVaultState,
        applyInferredExtensions,
        listInstalledModules,
        NoteRef,
        vaultIsFresh,
        writeSampleVault;
import 'package:anthorum_core/project_vault.dart' show projectVaultPage;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/anthorum_home.dart';
import '../battery_mode.dart';
import '../sync_when.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_ui/folder_secrets.dart';
import '../diagnostics/error_reports.dart';
import '../first_page.dart';
import '../group_spaces.dart' show settledGroupSpace;
import '../module_pack_io.dart';
import '../nextcloud_sync.dart';
import '../online_access.dart';
import '../p2p/p2p_node.dart';
import '../sample_vault.dart';
import '../scanner.dart';
import '../task_scheduler.dart';
import '../thing_delete.dart' show deletionHalfDone, settleThings;
import '../vault.dart';
import '../vault_bin.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/table/list_shell.dart' show ListAction;
import 'package:anthorum_ui/vault_storage.dart';
import '../widgets/anthorum_password_dialog.dart';
import '../widgets/delete_vault_dialog.dart';
import '../widgets/primary_nav.dart' show kJournalPlace, kLibraryPlace;
import '../widgets/start_page.dart';
import '../widgets/vaults_sheet.dart';
import '../workspace_controller.dart' show WorkspaceSyncWrites;
import 'back_view.dart';
import 'home_flow.dart';

/// A finished start page: the [way], a computer's own Anthorum folder
/// ([home]) and a vault outside it to open ([existing]).
typedef _Start = ({StartWay way, String? home, String? existing});

/// What [VaultLifecycleFlow] needs from the home screen besides [HomeHost].
abstract interface class VaultLifecycleHost implements HomeHost {
  set vaultRegistry(VaultRegistry? value);

  VaultEntry? get activeRegistryEntry;

  Future<void> askKeepSyncingOnce();

  Future<bool> mutateNoteHeader(
    NoteRef note,
    String Function(String) transform,
  );

  List<BackView> get backViews;

  BatteryMode? get batteryMode;

  Future<void> checkLiveShare({bool quiet});

  int get destinationGeneration;

  Future<void> dropVaultDatabase(VaultEntry entry);

  String get mode;

  set mode(String value);

  void Function(ThemeMode)? get onThemeModeChanged;

  int get primaryDestination;

  set primaryDestination(int value);

  Future<void> saveLeftTakes();

  Future<void> showDevices();

  /// Asks for a code and adds the box it is for.
  Future<void> addBoxByCode();

  Future<void> openInvitation();

  Future<bool> showSyncSettings();

  Future<void> lookGroupEnded();

  /// Undoes a project's move that a stop of the app cut off.
  Future<void> settleProjectMoves();

  Future<void> startP2p({bool force, bool shown});

  Future<void> stopP2p();

  Future<void> syncClosedP2p();

  void followSyncWhen(VaultRegistry registry);

  Future<void> leaveClosedVault(String id);

  TaskScheduler get taskScheduler;

  bool get vaultOpening;
}

class VaultLifecycleFlow extends HomeFlow<VaultLifecycleHost> {
  VaultLifecycleFlow(super.home);

  String? selectedTag;

  /// How long a deletion waits for a running sync to stop.
  @visibleForTesting
  Duration stopSyncWithin = const Duration(seconds: 10);

  /// Says on the status line that [what] failed, and logs the error.
  void _statusFailed(String what, Object error) {
    final line = failedLine(what, error);
    if (mounted) rebuild(() => workspace.status = line);
  }

  /// The move-to-app-storage backup, or null once the user deleted it (the
  /// sync screen kept showing a folder that no longer existed).
  Future<String?> existingBackup(String? location) async {
    if (location == null) return null;
    try {
      final exists = location.startsWith('content://')
          ? (await AndroidTreeVaultStorage(
              uri: location,
              name: '',
            ).list()).isNotEmpty
          : await Directory(location).exists();
      return exists ? friendlyVaultPath(location) : null;
    } catch (error, stack) {
      // Android answers with an error for a folder that is gone.
      unawaited(AppLog.instance?.record('look for the backup', error, stack));
      return null;
    }
  }

  void _closeVault(String message, {NextcloudConfig? nextCloud}) {
    selectedTag = null;
    home.backViews.clear();
    home.primaryDestination = 0;
    home.mode = 'normal';
    workspace.close(message, nextCloud: nextCloud);
  }

  Future<void> open() async {
    try {
      try {
        await home.taskScheduler.initialize(
          (path) => unawaited(openPath(path)),
        );
      } catch (_) {
        // Notifications are optional on unsupported/test platforms.
      }
      // A computer picks its Anthorum folder before anything is read from it;
      // a phone shows the same page once it knows there are no notes yet.
      var start = await _settleAnthorumHome();
      if (AnthorumHome.homeChoicePending) return;
      await _unlockFolderSecrets();
      final registry = await VaultRegistry.load();
      home.vaultRegistry = registry;
      if (context.mounted) showLoadWarning(context, registry.loadWarning);
      if (context.mounted) showLoadWarning(context, AnthorumHome.moveWarning);
      workspace.deviceId = registry.deviceId;
      workspace.onCloudSynced = (id, at) => unawaited(
        registry
            .setCloudSynced(id, at)
            .catchError(
              (Object error, StackTrace stack) =>
                  AppLog.instance?.record('keep the sync time', error, stack),
            ),
      );
      workspace.deviceName = P2pNode.instance.deviceName;
      home.onThemeModeChanged?.call(themeModeFromName(registry.themeMode));
      home.batteryMode?.setting = BatteryModeSetting.parse(
        registry.batteryMode,
      );
      home.followSyncWhen(registry);
      if (home.onDevice) OnlineAccess.instance?.follow(registry);
      if (Platform.isAndroid) {
        if (registry.entries.isEmpty) {
          start = await _askStart();
          if (start == null) return;
          // A folder is already registered by the choice itself.
          if (registry.entries.isEmpty) {
            await registry.select(await registry.createAppLocal('My notes'));
          }
        } else if (vaultNeedsAndroidTreeMigration(registry.active)) {
          if (!await _migrateAndroidVault(registry.active)) {
            _closeVault('Choose a box folder to continue');
            return;
          }
        }
      }
      if (Platform.isIOS && !registry.onboardingComplete) {
        start = await _askStart();
        if (start == null) return;
      }
      // Once, and only in a test version that can send reports.
      final reports = ErrorReports.instance;
      await reports.ready;
      if (reports.shouldAsk && context.mounted) {
        await reports.answer(await askErrorReports(context));
      }
      reports.vaultNumbers = () => {
        'pages': ?workspace.index?.notes.length,
        'conflicts': workspace.syncConflicts.length,
      };
      var active = registry.active;
      try {
        final storage = active.storage;
        // A vault from before the rename keeps its settings in `.tylog/`:
        // move it to `.anthorum/` first, or the check below takes it for
        // lost folder access (0.43.0 asked for access again on the P30).
        final access =
            storage is! AndroidTreeVaultStorage || await storage.hasAccess();
        if (storage is AndroidTreeVaultStorage && access) {
          await adoptLegacyVaultState(storage);
          // Killed while it replaced one of the app's own files: put it back
          // before anything reads it and starts from nothing.
          for (final folder in const [
            '.anthorum',
            '_system',
            '_system/settings',
          ]) {
            try {
              await recoverStrandedWrites(
                storage,
                await storage.list(path: folder),
              );
            } on PlatformException {
              // Not there yet.
            }
          }
        }
        if (storage is AndroidTreeVaultStorage &&
            (!access || !await storage.exists(Vault.settingsPath))) {
          throw PlatformException(
            code: 'saf_access_lost',
            message: 'Box folder access must be granted again',
          );
        }
        await registry.checkFolder(active);
        await Vault.withStorage(storage).ensureCreated(
          createIfMissing:
              active.storageKind != 'android-tree' &&
              !vaultNeedsAndroidTreeMigration(active),
        );
      } on PlatformException {
        if (active.storageKind != 'android-tree') rethrow;
        final selected = await _chooseAndroidVault(
          allowEmpty: false,
          requiredUri: active.treeUri,
        );
        if (selected == null) {
          _closeVault('Folder access is required to open this box');
          return;
        }
        active = await registry.rebindTree(active, selected.selection);
        await Vault.withStorage(
          active.storage,
        ).ensureCreated(createIfMissing: false);
      } on StateError catch (error) {
        if (active.storageKind == 'android-tree' || !context.mounted) rethrow;
        final made = await askNewVault(
          context,
          registry,
          active,
          error.message,
        );
        if (made == null) {
          _closeVault('${active.name} did not open: ${error.message}');
          return;
        }
        active = made;
        await registry.select(active);
      }
      if (start?.existing case final existing?) {
        // The default first vault was never made: open theirs instead.
        final unused = active;
        active = await registry.add(existing);
        await registry.select(active);
        if (unused.id != active.id && !await Directory(unused.path).exists()) {
          await registry.forget(unused);
        }
        await Vault.withStorage(active.storage).ensureCreated();
      }
      await openVault(active, trigger: 'startup');
      if (start?.way
          case StartWay.fresh || StartWay.sample || StartWay.invitation) {
        await _settleNewVault();
      }
      if (start?.way
          case final way? &&
              (StartWay.device || StartWay.code || StartWay.nextcloud)) {
        unawaited(connectStart(way));
      } else if (!registry.onboardingComplete) {
        await registry.completeOnboarding();
      }
      // Their own empty vault is ready behind it, for when they are done.
      if (start?.way == StartWay.sample) await openSampleVault();
      if (start?.way == StartWay.invitation) unawaited(home.openInvitation());
      unawaited(VaultBin.of(registry).purge(registry));
    } catch (e) {
      _closeVault(
        failedLine(kOpenFailed, e),
        nextCloud: home.activeRegistryEntry?.cloud,
      );
    }
  }

  /// Opens the page that connects the other device or Nextcloud ([way]).
  /// Closing it without connecting shows the start page again: the person may
  /// have wanted one of the other choices.
  Future<void> connectStart(StartWay way) async {
    final registry = vaultRegistry!;
    final first = registry.active;
    try {
      while (true) {
        if (way == StartWay.device) {
          await home.showDevices();
        } else if (way == StartWay.code) {
          await home.addBoxByCode();
        } else {
          await home.showSyncSettings();
        }
        final now = registry.active;
        if (now.id != first.id || now.peers.isNotEmpty || now.cloud != null) {
          // The box came beside their own, which is ready for later.
          if (way == StartWay.code) await _settleNewVault(first.storage);
          break;
        }
        final next = await _askStart();
        if (next == null) return;
        way = next.way;
        if (way case StartWay.device || StartWay.code || StartWay.nextcloud) {
          continue;
        }
        if (way == StartWay.fresh) {
          await _settleNewVault();
          break;
        }
        if (way == StartWay.sample) {
          await _settleNewVault();
          await openSampleVault();
          break;
        }
        if (way == StartWay.invitation) {
          await _settleNewVault();
          unawaited(home.openInvitation());
          break;
        }
        if (next.existing case final existing?) {
          await registry.select(await registry.add(existing));
        }
        await openVault(registry.active);
        // Their own notes replace the empty vault made for this start.
        if (registry.activeId != first.id &&
            await vaultIsFresh(first.storage)) {
          await registry.forget(first);
        }
        break;
      }
      if (!registry.onboardingComplete) await registry.completeOnboarding();
    } catch (error) {
      _statusFailed('Could not connect', error);
    }
  }

  /// A copied Anthorum folder on a new computer: asks the Anthorum password
  /// once, so saved passwords (sync, AI keys) work here too. Cancel skips it
  /// for this start; Settings › Lock and backup can change it later.
  Future<void> _unlockFolderSecrets() async {
    if (!AnthorumHome.active) return;
    await FolderSecrets.load();
    var wrong = false;
    while (FolderSecrets.needsUnlock) {
      if (!context.mounted) return;
      // No frame: shows AnthorumPasswordDialog, which is under "framed"
      final password = await showDialog<String>(
        context: context,
        builder: (_) => unlockAnthorumDialog(wrong: wrong),
      );
      if (password == null) return;
      wrong = !await FolderSecrets.unlock(password);
    }
  }

  /// First start on a computer: the start page, then the Anthorum folder is
  /// made where it says (docs/app-folders.md). Null once a folder is chosen,
  /// on phones and in tests.
  Future<_Start?> _settleAnthorumHome() async {
    if (!AnthorumHome.homeChoicePending) return null;
    final start = await _askStart();
    if (start != null) await settleAnthorumHome(start.home);
    return start;
  }

  /// Shows the start page until a choice holds: closing a folder picker, or
  /// picking a folder without notes, comes back to it.
  Future<_Start?> _askStart() async {
    while (true) {
      if (!context.mounted) return null;
      final choice = await askStart(
        context,
        onChangeFolder: AnthorumHome.homeChoicePending
            ? _pickAnthorumHome
            : null,
        canOpenFolder: !Platform.isIOS,
        canOpenInvitation: true,
      );
      if (choice == null) return null;
      if (choice.way != StartWay.folder) {
        return (way: choice.way, home: choice.folder, existing: null);
      }
      if (Platform.isAndroid) {
        final selected = await _chooseAndroidVault(allowEmpty: false);
        if (selected == null) continue;
        final registry = vaultRegistry!;
        await registry.select(await registry.addTree(selected.selection));
        return (way: choice.way, home: null, existing: null);
      }
      final picked = await FilePicker.getDirectoryPath(
        dialogTitle: 'Choose the folder with your pages',
      );
      if (picked == null) continue;
      switch (await findNotesFolder(picked)) {
        case (home: final homeFolder?, notes: _)
            when !AnthorumHome.homeChoicePending:
          // This computer has its Anthorum folder already: only the notes.
          return (
            way: choice.way,
            home: null,
            existing: '$homeFolder${Platform.pathSeparator}Vault',
          );
        case (home: final homeFolder?, notes: _):
          return (way: choice.way, home: homeFolder, existing: null);
        case (home: _, notes: final notes?):
          return (way: choice.way, home: choice.folder, existing: notes);
        case _:
          if (!context.mounted) return null;
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('No Anthorum pages here'),
              content: Text(
                'Anthorum found no pages of its own in $picked. '
                'Nothing was changed.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Back'),
                ),
              ],
            ),
          );
      }
    }
  }

  Future<String?> _pickAnthorumHome() async {
    final picked = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose where the Anthorum folder goes',
    );
    if (picked == null) return null;
    return picked.split(RegExp(r'[\\/]')).last == 'Anthorum'
        ? picked
        : '$picked${Platform.pathSeparator}Anthorum';
  }

  Future<void> openVault(VaultEntry entry, {String? trigger}) async {
    if (vaultNeedsAndroidTreeMigration(entry)) {
      if (!await _migrateAndroidVault(entry)) {
        _closeVault('Choose a box folder to continue', nextCloud: entry.cloud);
        return;
      }
      return openVault(vaultRegistry!.active, trigger: trigger);
    }
    // At start-up the choice counts from the first frame: a tap on Library
    // often comes before the vault is found and this runs.
    final destination = home.vaultOpening ? 0 : home.destinationGeneration;
    await workspace.openVault(entry, trigger: trigger);
    if (workspace.entry case final here? when here.id != entry.id) {
      // The page here could not be saved anywhere, so its vault stayed open.
      if (vaultRegistry?.activeId == entry.id) {
        await vaultRegistry!.select(here);
      }
      return;
    }
    if (workspace.projectBibsUnread && context.mounted) {
      showSnack(context, 'The references of a project can’t be read');
    }
    unawaited(home.saveLeftTakes());
    // A shared space on live updates asks the owner's device once on open;
    // the download happens only when a newer version is there.
    // Closed vaults first, so the open one's service takes over its own
    // vault from the background one.
    unawaited(
      // Before another device is asked: half a deletion is not to reach it.
      // A fault in one step must not keep the open box from its devices.
      _settleThings()
          .catchError(_recordStart)
          .then((_) => home.syncClosedP2p())
          .catchError(_recordStart)
          .then((_) async {
            // Half a deletion is still here ([settleThings]).
            if (vault case final here?
                when NextcloudSync.isStopped(here.storage)) {
              return;
            }
            if (entry.shareSource == null) return home.startP2p();
            if (SyncWhen.instance.holds(entry.id)) return;
            await home.checkLiveShare(quiet: true);
          }),
    );
    unawaited(home.askKeepSyncingOnce());
    final opened = vault;
    groupVault = opened != null && await _isGroup(opened);
    groupPacks = groupVault ? await _packsOf(opened!) : const [];
    final project = opened == null ? null : await _projectPage(opened);
    if (vault != opened) return;
    // A shared vault's journal is empty for who joined it, and so is the one
    // of a project that was moved to its own vault.
    final shared =
        groupVault || workspace.shareSpace != null || project != null;
    if (mounted) {
      rebuild(() {
        selectedTag = null;
        home.backViews.clear();
        // Who went to another place while it opened stays there.
        if (destination == home.destinationGeneration) {
          home.primaryDestination = shared ? kLibraryPlace : kJournalPlace;
          home.mode = shared ? 'library' : 'normal';
          if (opened != null) {
            unawaited(_openFirstPage(opened, shared: shared, project: project));
          }
        }
      });
    }
    if (groupVault) unawaited(home.lookGroupEnded());
  }

  /// Several people edit the open vault, so one of them chooses where it opens.
  bool groupVault = false;

  /// The packs installed into it: a mark on one of their pages does not count.
  var groupPacks = const <String>[];

  Future<List<String>> _packsOf(Vault opened) async {
    try {
      return [
        for (final pack in await listInstalledModules(opened.storage)) pack.id,
      ];
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('list the extensions', error, stack));
      return const [];
    }
  }

  Future<bool> _isGroup(Vault opened) async {
    try {
      if (!await isGroupVault(opened.storage)) return false;
      await settledGroupSpace(opened.storage);
      return true;
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('look who shares it', error, stack));
      return false;
    }
  }

  Future<String?> _projectPage(Vault opened) async {
    try {
      return await projectVaultPage(opened.storage);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('look for its project', error, stack));
      return null;
    }
  }

  /// Opens the vault's first page once its pages are known, unless the person
  /// went somewhere meanwhile.
  Future<void> _openFirstPage(
    Vault opened, {
    required bool shared,
    String? project,
  }) async {
    final generation = home.destinationGeneration;
    final mode = home.mode, note = workspace.note;
    try {
      final packs = await listInstalledModules(opened.storage);
      if (!await _pagesKnown(opened)) return;
      if (!mounted ||
          vault != opened ||
          generation != home.destinationGeneration ||
          home.mode != mode ||
          workspace.note != note ||
          workspace.dirty) {
        return;
      }
      final pages = index!;
      final page = shared
          ? sharedFirstPage(
              pages,
              shareOpen: workspace.shareSpace?.open ?? project,
              packs: [for (final p in packs) p.id],
            )
          : markedFirstPage(pages.notes, packs: [for (final p in packs) p.id]);
      if (page != null) await openPath(page);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('open the first page', error, stack));
    }
  }

  /// Waits for the first index of [opened]; false when it closed before that.
  Future<bool> _pagesKnown(Vault opened) {
    final known = Completer<bool>();
    void look() {
      if (known.isCompleted) return;
      if (!mounted || vault != opened) return known.complete(false);
      if (index != null && !workspace.indexing) known.complete(true);
    }

    workspace.addListener(look);
    look();
    return known.future.whenComplete(() {
      if (mounted) workspace.removeListener(look);
    });
  }

  /// "Open this vault here" for [page]; null where nobody chooses.
  ListAction? firstPageItem(NoteRef? page) =>
      page == null ||
          !groupVault ||
          workspace.noteIsExtension ||
          ofPack(page, groupPacks)
      ? null
      : firstPageAction(page, () => unawaited(_markFirstPage(page)));

  Future<void> _markFirstPage(NoteRef page) async {
    final pages = index;
    if (pages == null) return;
    final on = !isFirstPage(page);
    if (!await markFirstPage(pages, page, home.mutateNoteHeader)) return;
    await workspace.refreshIndex(updateStatus: false, always: true);
    if (!context.mounted) return;
    final name = workspace.entry?.name ?? 'This box';
    showSnack(
      context,
      on
          ? '$name now opens on “${page.title}”'
          : '$name no longer opens on “${page.title}”',
    );
  }

  static void _recordStart(Object error, StackTrace stack) =>
      unawaited(AppLog.instance?.record('start device sync', error, stack));

  /// A trip or book whose deletion a stop of the app cut off is whole again.
  Future<void> _settleThings() async {
    final opened = vault;
    if (opened == null) return;
    await home.settleProjectMoves();
    if (vault != opened) return;
    try {
      final back = await settleThings(opened);
      if (vault != opened) return;
      if (context.mounted && NextcloudSync.isStopped(opened.storage)) {
        showSnack(
          context,
          'Not everything that was being deleted could be written back. Sync '
          'waits until it is. Make room, then open Anthorum again.',
        );
      }
      if (back.isEmpty) return;
      await workspace.refreshIndex(updateStatus: false, always: true);
      workspace.queueCloudSync();
      if (!context.mounted) return;
      showSnack(
        context,
        'Anthorum closed while it deleted ${back.join(', ')}. Everything is '
        'back; delete it again if you want.',
      );
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('settle deletions', error, stack));
    }
  }

  Future<void> switchVault(VaultEntry entry) async {
    final registry = vaultRegistry;
    if (registry == null || registry.activeId == entry.id) return;
    if (!await saveToLeave()) return;
    if (vaultNeedsAndroidTreeMigration(entry)) {
      if (!await _migrateAndroidVault(entry)) {
        _closeVault('Choose a box folder to continue', nextCloud: entry.cloud);
        return;
      }
      return openVault(registry.active);
    }
    if (!context.mounted) return;
    await openRegisteredVault(context, registry, entry, openVault);
  }

  /// Another vault became the open one: the same check as at start.
  Future<void> _openActive() async {
    final r = vaultRegistry!;
    if (!mounted) return;
    await openRegisteredVault(
      context,
      r,
      r.active,
      openVault,
      refused: _closeVault,
    );
  }

  Future<bool> pickVault({bool closeCurrent = true}) async {
    if (closeCurrent && !await saveToLeave()) return false;
    if (!context.mounted) return false;
    if (closeCurrent && Navigator.canPop(context)) Navigator.pop(context);
    if (Platform.isAndroid) {
      final appStorage = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('Add or create box'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('New box in app storage (fast, recommended)'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('External folder (slower)'),
            ),
          ],
        ),
      );
      if (appStorage == null || !context.mounted) return false;
      if (appStorage) return _createAppLocalVault();
      final selected = await _chooseAndroidVault(allowEmpty: true);
      if (selected == null) return false;
      final selection = selected.selection;
      final storage = AndroidTreeVaultStorage(
        uri: selection.uri,
        name: selection.name,
      );
      try {
        final next = Vault.withStorage(storage);
        await next.ensureCreated();
        final registry = vaultRegistry!;
        final entry = await registry.addTree(selection);
        await registry.select(entry);
        await openVault(entry);
        if (selected.inspection.kind == VaultStorageKind.empty) {
          await _settleNewVault();
        }
        return true;
      } catch (error) {
        _statusFailed('Could not open the folder', error);
        return false;
      }
    }
    final path = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose box folder',
    );
    if (path == null) return false;
    final bool isNew;
    try {
      final found = LocalVaultStorage(Directory(path));
      isNew = (await inspectVaultStorage(found)).kind == VaultStorageKind.empty;
      final probe = File(
        '$path/.anthorum-access-${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await writeFileAtomic(probe, utf8.encode('ok'));
      await probe.delete();
    } catch (e) {
      _statusFailed('Could not use the folder', e);
      return false;
    }
    final registry = vaultRegistry!;
    final entry = await registry.add(path);
    await switchVault(entry);
    if (registry.activeId != entry.id) {
      await registry.select(entry);
      await openVault(entry);
    }
    if (isNew) await _settleNewVault();
    return true;
  }

  /// A new vault starts with the core only. The others appear with their first
  /// content; OpenLabTwin and Developer never do, which this marks (CX.2).
  Future<void> _settleNewVault([VaultStorage? closed]) async {
    final storage = closed ?? workspace.vault?.storage;
    // Only a vault that was never used: an existing one keeps its extensions.
    if (storage == null || !await vaultIsFresh(storage)) return;
    try {
      await applyInferredExtensions(storage, const {});
      await workspace.reloadKindRegistry();
    } catch (error) {
      _statusFailed('Could not save the extensions', error);
    }
  }

  /// Opens the sample vault: the one made earlier, or a new one dated around
  /// today. It lives in app storage, apart from the person's own notes.
  Future<void> openSampleVault() => _openMadeVault(
    sampleVaultName,
    known: 'notes/start-here.typ',
    load: loadSampleVault,
  );

  /// Extensions > Browse: a vault from the market. A newer version has another
  /// name, so it is a fresh copy and the one before stays as it is.
  Future<void> openPackVault(ModulePack pack) => _openMadeVault(
    '${pack.name} ${pack.version}',
    // A path without a date in it: those change from day to day.
    known: pack.vaultFiles.keys.firstWhere(
      (path) => !path.contains('__'),
      orElse: () => pack.vaultFiles.keys.first,
    ),
    load: () async => pack.vaultFiles,
  );

  /// Opens the vault called [name] in app storage, made from [load] the first
  /// time. [known] is a file only that vault has.
  Future<void> _openMadeVault(
    String name, {
    required String known,
    required Future<Map<String, List<int>>> Function() load,
  }) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (!await saveToLeave()) return;
    VaultEntry? made;
    VaultEntry? entry;
    try {
      for (final e in registry.entries) {
        // A vault of their own may have the same name.
        if (e.storageKind == 'app-local' &&
            e.name == name &&
            await e.storage.exists(known)) {
          entry = made = e;
          break;
        }
      }
      if (entry == null) {
        final files = await load();
        entry = await registry.createAppLocal(name);
        await writeSampleVault(entry.storage, files, today: DateTime.now());
      }
    } catch (error) {
      // Half a vault is no use: take it away, so the next tap starts anew.
      if (made == null && entry != null) await registry.delete(entry);
      _statusFailed('Could not make the box $name', error);
      return;
    }
    await switchVault(entry);
  }

  Future<bool> _createAppLocalVault() async {
    final name = TextEditingController(text: 'My box');
    final confirmed = await showConfirmDialog(
      context,
      title: 'New box in app storage',
      contentBuilder: (context) => TextField(
        controller: name,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Box name'),
      ),
      confirmChanges: name,
      canConfirm: () => name.text.trim().isNotEmpty,
      confirmLabel: 'Create',
    );
    final value = name.text.trim();
    if (!confirmed || !mounted) return false;
    try {
      final registry = vaultRegistry!;
      final entry = await registry.createAppLocal(value);
      await registry.select(entry);
      await openVault(entry);
      await _settleNewVault();
      return true;
    } catch (error) {
      _statusFailed('Could not create the box', error);
      return false;
    }
  }

  Future<void> moveVaultToAppStorage(VaultEntry entry) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Move to app storage?',
      message:
          'The box is copied into app storage and opened from there. '
          'The original folder is left untouched as a backup. '
          'Uninstalling Anthorum deletes app storage, so keep Nextcloud sync on.'
          '${entry.cloud == null ? '\nWarning: this box has no Nextcloud sync configured.' : ''}',
      confirmLabel: 'Copy and open',
    );
    if (!confirmed || !context.mounted) return;
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted) return;
    final progress = ValueNotifier<(int, int)>((0, 0));
    final navigator = Navigator.of(context, rootNavigator: true);
    // No frame: progress only: it closes by itself when the work ends
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Moving box'),
          content: ValueListenableBuilder<(int, int)>(
            valueListenable: progress,
            builder: (context, value, _) => Text(
              value.$2 == 0
                  ? 'Preparing copy…'
                  : 'Copying ${value.$1} / ${value.$2}',
            ),
          ),
        ),
      ),
    );
    Object? failure;
    final previous = vaultRegistry!.active;
    try {
      await workspace.pauseForVaultCopy();
      await vaultRegistry!.moveToAppStorage(
        entry,
        onProgress: (done, total) => progress.value = (done, total),
        onOpen: (moved) async {
          await openVault(moved);
          if (workspace.vault == null || workspace.entry?.path != moved.path) {
            throw StateError(workspace.status);
          }
        },
      );
    } catch (error) {
      failure = error;
      if (workspace.vault == null ||
          workspace.entry?.path != previous.path ||
          workspace.entry?.storageKind != previous.storageKind) {
        try {
          await openVault(previous);
        } catch (rollbackError) {
          failedLine('Reopen after a failed move', rollbackError);
        }
      }
    } finally {
      workspace.resumeAfterVaultCopy();
      navigator.pop();
      await dialog;
      progress.dispose();
    }
    if (failure != null && context.mounted) {
      final line = failedLine('Move failed; original kept', failure);
      rebuild(() => workspace.status = line);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('The box was not moved'),
          content: Text(line),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
  }

  Future<bool> _migrateAndroidVault(VaultEntry entry) async {
    final selected = await _chooseAndroidVault(allowEmpty: true);
    if (selected == null) return false;
    final selection = selected.selection;
    try {
      final registry = vaultRegistry!;

      Future<void> adoptSelectedVault() async {
        final storage = AndroidTreeVaultStorage(
          uri: selection.uri,
          name: selection.name,
        );
        await Vault.withStorage(storage).ensureCreated();
        final replacement = await registry.addTree(selection);
        await registry.select(replacement);
        await registry.forget(entry);
      }

      if (selected.inspection.kind == VaultStorageKind.validVault) {
        await adoptSelectedVault();
      } else {
        final source = await inspectVaultStorage(entry.storage);
        if (source.kind == VaultStorageKind.validVault) {
          final migrated = await registry.migrateToTree(entry, selection);
          await registry.select(migrated);
        } else if (source.kind == VaultStorageKind.empty) {
          await adoptSelectedVault();
        } else {
          throw StateError(
            'The previous app box is not a valid v5 box; its files were kept.',
          );
        }
      }
      return true;
    } catch (error) {
      _statusFailed('Move failed; original kept', error);
      return false;
    }
  }

  Future<({AndroidTreeSelection selection, VaultStorageInspection inspection})?>
  _chooseAndroidVault({required bool allowEmpty, String? requiredUri}) async {
    Future<bool> chooseAgain(String message) async {
      if (!context.mounted) return false;
      return showConfirmDialog(
        context,
        title: 'Folder cannot be used',
        message: message,
        confirmLabel: 'Choose another folder',
        barrierDismissible: false,
      );
    }

    var explainAccess = true;
    while (context.mounted) {
      AndroidTreeSelection? selection;
      try {
        selection = !explainAccess
            ? await AndroidTreeVaultStorage.pick()
            : context.mounted
            ? await requestAndroidVaultAccess(context)
            : null;
        explainAccess = false;
      } catch (error) {
        if (!await chooseAgain(
          failedLine('Anthorum could not open this folder', error),
        )) {
          return null;
        }
        continue;
      }
      if (selection == null) return null;
      final storage = AndroidTreeVaultStorage(
        uri: selection.uri,
        name: selection.name,
      );
      VaultStorageInspection? inspection;
      Object? inspectionError;
      try {
        inspection = await inspectVaultStorage(storage);
        final acceptedKind =
            inspection.kind == VaultStorageKind.validVault ||
            allowEmpty && inspection.kind == VaultStorageKind.empty;
        if (acceptedKind &&
            (requiredUri == null || selection.uri == requiredUri)) {
          if (inspection.kind == VaultStorageKind.empty) {
            if (!context.mounted) return null;
            if (!await showConfirmDialog(
              context,
              title: 'Empty folder selected',
              message:
                  'This folder looks empty — is this the right box? '
                  'You can re-pick it or use this folder anyway.',
              confirmLabel: 'Use anyway',
              cancelLabel: 'Choose another folder',
              barrierDismissible: false,
            )) {
              continue;
            }
          }
          await storage.persistAccess();
          return (selection: selection, inspection: inspection);
        }
      } catch (error) {
        inspectionError = error;
      }
      final message = inspectionError != null
          ? failedLine('Anthorum could not read this folder', inspectionError)
          : requiredUri != null && selection.uri != requiredUri
          ? 'This is a different folder. Select the original box folder.'
          : inspection!.kind == VaultStorageKind.incompatibleVault
          ? 'This folder has a malformed or unsupported Anthorum box marker.'
          : allowEmpty
          ? 'This folder contains other files. Choose an empty folder or an existing Anthorum box.'
          : 'This folder holds no Anthorum pages. Choose the folder they are in.';
      if (!await chooseAgain(message)) return null;
    }
    return null;
  }

  /// Takes [entry] off the list; its files stay. [asked]: a question before
  /// this one said so and got a yes.
  Future<void> forgetVault(VaultEntry entry, {bool asked = false}) async {
    final confirmed =
        asked ||
        await showConfirmDialog(
          context,
          title: 'Take this box off the list?',
          message:
              'The files of ${entry.name} stay as they are on this device, and you can add the box again later. Only its search index is deleted.',
          confirmLabel: 'Take off',
        );
    if (!confirmed || !mounted) return;
    final registry = vaultRegistry!;
    if (entry.id == registry.activeId &&
        dirty &&
        !await save(syncAfter: false)) {
      return;
    }
    try {
      final wasActive = entry.id == registry.activeId;
      if (wasActive) {
        workspace.cancelPendingWork();
      } else {
        await home.leaveClosedVault(entry.id);
      }
      await registry.forget(entry);
      if (registry.entries.isEmpty) {
        _closeVault('Forgot ${entry.name}; add a box to continue');
        await home.dropVaultDatabase(entry);
        return;
      }
      if (wasActive) await _openActive();
      await home.dropVaultDatabase(entry);
      if (mounted) {
        rebuild(() => workspace.status = 'Forgot ${entry.name}; files kept');
      }
    } catch (e) {
      _statusFailed('Could not take it off the list', e);
      unawaited(home.syncClosedP2p());
    }
  }

  Future<void> deleteVault(VaultEntry entry) async {
    final registry = vaultRegistry!;
    if (!await askDeleteVault(context, entry, registry: registry) ||
        !context.mounted) {
      return;
    }
    await removeVault(entry);
  }

  /// Deletes [entry] without asking, into Recently deleted where it can be.
  /// [onBack] runs after Undo; [quiet] leaves the message to the caller. False
  /// when the vault is still there; the status line then says why.
  Future<bool> removeVault(
    VaultEntry entry, {
    Future<void> Function()? onBack,
    bool quiet = false,
  }) async {
    final registry = vaultRegistry!;
    if (entry.id == registry.activeId &&
        dirty &&
        !await save(syncAfter: false)) {
      return false;
    }
    final wasActive = registry.activeId == entry.id;
    final storage = entry.storage;
    var removed = false;
    NextcloudSync.stopFor(storage);
    try {
      if (wasActive) {
        workspace.cancelPendingWork();
        await home.stopP2p();
      } else {
        await home.leaveClosedVault(entry.id);
      }
      // A file still arriving would make the folder that is gone again. Also a
      // closed vault can have a run left from when it was open.
      final wait = Stopwatch()..start();
      while (NextcloudSync.isRunning(storage) ||
          wasActive && workspace.syncWrites) {
        if (wait.elapsed >= stopSyncWithin) {
          throw StateError(
            'A sync of this box is still running. Try again in a moment.',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final bin = VaultBin.of(registry);
      final gone = await bin.remove(registry, entry);
      removed = true;
      if (shouldCreateDefaultReplacementVault(
        entriesEmpty: registry.entries.isEmpty,
      )) {
        final path = await bin.freePath(await firstVaultPath());
        await Vault(Directory(path)).ensureCreated();
        await registry.select(await registry.add(path));
      }
      if (registry.entries.isEmpty && Platform.isAndroid) {
        _closeVault('Choose a box folder to continue');
        await home.dropVaultDatabase(entry);
        await open();
        return removed;
      }
      if (wasActive && registry.entries.isNotEmpty) await _openActive();
      await home.dropVaultDatabase(entry);
      if (context.mounted) {
        rebuild(() => workspace.status = 'Deleted ${entry.name}');
        if (gone != null && !quiet) {
          offerUndoDelete(context, registry, gone, onBack: onBack);
        }
      }
    } catch (e) {
      if (context.mounted) {
        rebuild(
          () => workspace.status =
              entry.storageKind == 'android-tree' &&
                  e is! TimeoutException &&
                  e is! StateError
              ? failedLine('Delete ${entry.name} in Android Files instead', e)
              : failedLine('Delete failed; box kept', e),
        );
        unawaited(home.startP2p());
        unawaited(home.syncClosedP2p());
        if (wasActive) workspace.startCloudPolling();
      }
    } finally {
      // A box that stays with half a deletion in it stays stopped.
      if (removed || !deletionHalfDone(storage)) {
        NextcloudSync.allowAgain(storage);
      }
    }
    return removed;
  }
}
