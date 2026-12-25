part of '../app_mobile.dart';

/// A finished start page: the [way], a computer's own Anthorum folder
/// ([home]) and a vault outside it to open ([existing]).
typedef _Start = ({StartWay way, String? home, String? existing});

extension _VaultLifecycle on _HomeScreenState {
  void _closeVault(String message, {NextcloudConfig? nextCloud}) {
    selectedTag = null;
    _backViews.clear();
    primaryDestination = 0;
    mode = 'normal';
    workspace.close(message, nextCloud: nextCloud);
  }

  Future<void> _open() async {
    try {
      try {
        await taskScheduler.initialize((path) => unawaited(_openPath(path)));
      } catch (_) {
        // Notifications are optional on unsupported/test platforms.
      }
      // A computer picks its Anthorum folder before anything is read from it;
      // a phone shows the same page once it knows there are no notes yet.
      var start = await _settleAnthorumHome();
      if (AnthorumHome.homeChoicePending) return;
      await _unlockFolderSecrets();
      final registry = await VaultRegistry.load();
      vaultRegistry = registry;
      if (mounted) showLoadWarning(context, registry.loadWarning);
      if (mounted) showLoadWarning(context, AnthorumHome.moveWarning);
      workspace.deviceId = registry.deviceId;
      workspace.deviceName = P2pNode.instance.deviceName;
      widget.onThemeModeChanged?.call(themeModeFromName(registry.themeMode));
      _batteryMode?.setting = BatteryModeSetting.parse(registry.batteryMode);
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
            _closeVault('Choose a vault folder to continue');
            return;
          }
        }
      }
      if (Platform.isIOS && !registry.onboardingComplete) {
        start = await _askStart();
        if (start == null) return;
      }
      // Error reports of a test version are asked about here (GP.2):
      // askErrorReports in widgets/start_page.dart.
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
            message: 'Vault folder access must be granted again',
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
          _closeVault('Folder access is required to open this vault');
          return;
        }
        active = await registry.rebindTree(active, selected.selection);
        await Vault.withStorage(
          active.storage,
        ).ensureCreated(createIfMissing: false);
      } on StateError catch (error) {
        if (active.storageKind == 'android-tree' || !mounted) rethrow;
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
      await _openVault(active, trigger: 'startup');
      if (start?.way case StartWay.fresh || StartWay.sample) {
        await _settleNewVault();
      }
      if (start?.way
          case final way? && (StartWay.device || StartWay.nextcloud)) {
        unawaited(_connectStart(way));
      } else if (!registry.onboardingComplete) {
        await registry.completeOnboarding();
      }
      // Their own empty vault is ready behind it, for when they are done.
      if (start?.way == StartWay.sample) await _openSampleVault();
    } catch (e) {
      _closeVault('Open failed: $e', nextCloud: _activeRegistryEntry?.cloud);
    }
  }

  /// Opens the page that connects the other device or Nextcloud ([way]).
  /// Closing it without connecting shows the start page again: the person may
  /// have wanted one of the other choices.
  Future<void> _connectStart(StartWay way) async {
    final registry = vaultRegistry!;
    final first = registry.active;
    try {
      while (true) {
        if (way == StartWay.device) {
          await _showDevices();
        } else {
          await _showSyncSettings();
        }
        final now = registry.active;
        if (now.id != first.id || now.peers.isNotEmpty || now.cloud != null) {
          break;
        }
        final next = await _askStart();
        if (next == null) return;
        way = next.way;
        if (way == StartWay.device || way == StartWay.nextcloud) continue;
        if (way == StartWay.fresh) {
          await _settleNewVault();
          break;
        }
        if (way == StartWay.sample) {
          await _settleNewVault();
          await _openSampleVault();
          break;
        }
        if (next.existing case final existing?) {
          await registry.select(await registry.add(existing));
        }
        await _openVault(registry.active);
        // Their own notes replace the empty vault made for this start.
        if (registry.activeId != first.id &&
            await vaultIsFresh(first.storage)) {
          await registry.forget(first);
        }
        break;
      }
      if (!registry.onboardingComplete) await registry.completeOnboarding();
    } catch (error) {
      if (mounted) _rebuild(() => status = 'Could not connect: $error');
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
      if (!mounted) return;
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
      if (!mounted) return null;
      final choice = await askStart(
        context,
        onChangeFolder: AnthorumHome.homeChoicePending
            ? _pickAnthorumHome
            : null,
        canOpenFolder: !Platform.isIOS,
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
        dialogTitle: 'Choose the folder with your notes',
      );
      if (picked == null) continue;
      switch (await findNotesFolder(picked)) {
        case (home: final home?, notes: _) when !AnthorumHome.homeChoicePending:
          // This computer has its Anthorum folder already: only the notes.
          return (
            way: choice.way,
            home: null,
            existing: '$home${Platform.pathSeparator}Vault',
          );
        case (home: final home?, notes: _):
          return (way: choice.way, home: home, existing: null);
        case (home: _, notes: final notes?):
          return (way: choice.way, home: choice.folder, existing: notes);
        case _:
          if (!mounted) return null;
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('No Anthorum notes here'),
              content: Text(
                'Anthorum found no notes of its own in $picked. '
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

  Future<void> _openVault(VaultEntry entry, {String? trigger}) async {
    if (vaultNeedsAndroidTreeMigration(entry)) {
      if (!await _migrateAndroidVault(entry)) {
        _closeVault(
          'Choose a vault folder to continue',
          nextCloud: entry.cloud,
        );
        return;
      }
      return _openVault(vaultRegistry!.active, trigger: trigger);
    }
    // At start-up the choice counts from the first frame: a tap on Library
    // often comes before the vault is found and this runs.
    final destination = _vaultOpening ? 0 : _destinationGeneration;
    await workspace.openVault(entry, trigger: trigger);
    unawaited(_saveLeftTakes());
    // A shared space on live updates asks the owner's device once on open;
    // the download happens only when a newer version is there.
    // Closed vaults first, so the open one's service takes over its own
    // vault from the background one.
    unawaited(
      _syncClosedP2p().then(
        (_) => entry.shareSource != null
            ? _checkLiveShare(quiet: true)
            : _startP2p(),
      ),
    );
    unawaited(_askKeepSyncingOnce());
    if (mounted) {
      _rebuild(() {
        selectedTag = null;
        _backViews.clear();
        // Who went to another place while it opened stays there.
        if (destination == _destinationGeneration) {
          primaryDestination = 0;
          mode = 'normal';
        }
      });
    }
  }

  Future<void> _switchVault(VaultEntry entry) async {
    final registry = vaultRegistry;
    if (registry == null || registry.activeId == entry.id) return;
    if (dirty && !await _save(syncAfter: false)) return;
    var next = entry;
    if (vaultNeedsAndroidTreeMigration(next)) {
      if (!await _migrateAndroidVault(next)) {
        _closeVault('Choose a vault folder to continue', nextCloud: next.cloud);
        return;
      }
      next = registry.active;
    } else {
      await registry.select(next);
    }
    await _openVault(next);
  }

  Future<bool> _pickVault({bool closeCurrent = true}) async {
    if (closeCurrent && dirty && !await _save(syncAfter: false)) return false;
    if (!mounted) return false;
    if (closeCurrent && Navigator.canPop(context)) Navigator.pop(context);
    if (Platform.isAndroid) {
      final appStorage = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('Add or create vault'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('New vault in app storage (fast, recommended)'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('External folder (slower)'),
            ),
          ],
        ),
      );
      if (appStorage == null || !mounted) return false;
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
        await _openVault(entry);
        if (selected.inspection.kind == VaultStorageKind.empty) {
          await _settleNewVault();
        }
        return true;
      } catch (error) {
        if (mounted) {
          _rebuild(() => status = 'Could not open selected folder: $error');
        }
        return false;
      }
    }
    final path = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose vault folder',
    );
    if (path == null) return false;
    try {
      final probe = File('$path/.tylog-access-test.tmp');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
    } catch (e) {
      if (mounted) {
        _rebuild(() => status = 'Selected folder is not writable: $e');
      }
      return false;
    }
    final isNew =
        (await inspectVaultStorage(LocalVaultStorage(Directory(path)))).kind ==
        VaultStorageKind.empty;
    final registry = vaultRegistry!;
    final entry = await registry.add(path);
    await _switchVault(entry);
    if (registry.activeId != entry.id) {
      await registry.select(entry);
      await _openVault(entry);
    }
    if (isNew) await _settleNewVault();
    return true;
  }

  /// A new vault starts with the core only and keeps it that way: a later
  /// note never switches an extension on by itself (CX.2). Settings >
  /// Extensions adds them when they are needed.
  Future<void> _settleNewVault() async {
    final storage = workspace.vault?.storage;
    // Only a vault that was never used: an existing one keeps its extensions.
    if (storage == null || !await vaultIsFresh(storage)) return;
    try {
      await applyInferredExtensions(storage, const {});
      await workspace.reloadKindRegistry();
    } catch (error) {
      if (mounted) {
        _rebuild(() => status = 'Could not save the extensions: $error');
      }
    }
  }

  /// Opens the sample vault: the one made earlier, or a new one dated around
  /// today. It lives in app storage, apart from the person's own notes.
  Future<void> _openSampleVault() => _openMadeVault(
    sampleVaultName,
    known: 'notes/start-here.typ',
    load: loadSampleVault,
  );

  /// Extensions > Browse: a vault from the market. A newer version has another
  /// name, so it is a fresh copy and the one before stays as it is.
  Future<void> _openPackVault(ModulePack pack) => _openMadeVault(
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
    if (dirty && !await _save(syncAfter: false)) return;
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
      if (mounted) {
        _rebuild(() => status = 'Could not make the vault $name: $error');
      }
      return;
    }
    await _switchVault(entry);
  }

  Future<bool> _createAppLocalVault() async {
    final name = TextEditingController(text: 'My vault');
    final confirmed = await showConfirmDialog(
      context,
      title: 'New vault in app storage',
      contentBuilder: (context) => TextField(
        controller: name,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Vault name'),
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
      await _openVault(entry);
      await _settleNewVault();
      return true;
    } catch (error) {
      if (mounted) _rebuild(() => status = 'Could not create vault: $error');
      return false;
    }
  }

  Future<void> _moveVaultToAppStorage(VaultEntry entry) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Move to app storage?',
      message:
          'The vault is copied into app storage and opened from there. '
          'The original folder is left untouched as a backup. '
          'Uninstalling Anthorum deletes app storage, so keep Nextcloud sync on.'
          '${entry.cloud == null ? '\nWarning: this vault has no Nextcloud sync configured.' : ''}',
      confirmLabel: 'Copy and open',
    );
    if (!confirmed || !mounted) return;
    if (dirty && !await _save(syncAfter: false)) return;
    if (!mounted) return;
    final progress = ValueNotifier<(int, int)>((0, 0));
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Moving vault'),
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
          await _openVault(moved);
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
          await _openVault(previous);
        } catch (rollbackError) {
          failure =
              '$error; reopening the previous vault also failed: '
              '$rollbackError';
        }
      }
    } finally {
      workspace.resumeAfterVaultCopy();
      navigator.pop();
      await dialog;
      progress.dispose();
    }
    if (failure != null && mounted) {
      _rebuild(() => status = 'Move failed; original kept: $failure');
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Move failed; original kept'),
          content: Text('$failure'),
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
            'The previous app vault is not a valid v5 vault; its files were kept.',
          );
        }
      }
      return true;
    } catch (error) {
      if (mounted) {
        _rebuild(
          () => status = 'Vault migration failed; original kept: $error',
        );
      }
      return false;
    }
  }

  Future<({AndroidTreeSelection selection, VaultStorageInspection inspection})?>
  _chooseAndroidVault({required bool allowEmpty, String? requiredUri}) async {
    Future<bool> chooseAgain(String message) async {
      if (!mounted) return false;
      return showConfirmDialog(
        context,
        title: 'Folder cannot be used',
        message: message,
        confirmLabel: 'Choose another folder',
        barrierDismissible: false,
      );
    }

    var explainAccess = true;
    while (mounted) {
      AndroidTreeSelection? selection;
      try {
        selection = explainAccess
            ? await _requestAndroidVaultAccess()
            : await AndroidTreeVaultStorage.pick();
        explainAccess = false;
      } catch (error) {
        if (!await chooseAgain('Anthorum could not open this folder: $error')) {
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
            if (!mounted) return null;
            if (!await showConfirmDialog(
              context,
              title: 'Empty folder selected',
              message:
                  'This folder looks empty — is this the right vault? '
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
          ? 'Anthorum could not inspect this folder: $inspectionError'
          : requiredUri != null && selection.uri != requiredUri
          ? 'This is a different folder. Select the original vault folder.'
          : inspection!.kind == VaultStorageKind.incompatibleVault
          ? 'This folder has a malformed or unsupported Anthorum vault marker.'
          : allowEmpty
          ? 'This folder contains other files. Choose an empty folder or an existing Anthorum vault.'
          : 'This folder holds no Anthorum notes. Choose the folder they are in.';
      if (!await chooseAgain(message)) return null;
    }
    return null;
  }

  Future<AndroidTreeSelection?> _requestAndroidVaultAccess() async {
    final allowed = await showConfirmDialog(
      context,
      title: 'Choose the folder for your notes',
      message:
          'Android opens its folder picker next. Go to the folder with your '
          'notes, often inside your sync app\'s folder, then tap '
          '“Use this folder”. Anthorum sees only that folder.',
      confirmLabel: 'Choose folder',
      barrierDismissible: false,
    );
    if (!allowed || !mounted) return null;
    return AndroidTreeVaultStorage.pick();
  }

  Future<void> _forgetVault(VaultEntry entry) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Disconnect this vault?',
      message:
          '${entry.name} will be removed from this list and its search index is deleted from this device. Its files stay on disk untouched, and you can re-add the vault later.',
      confirmLabel: 'Disconnect',
    );
    if (!confirmed || !mounted) return;
    final registry = vaultRegistry!;
    if (entry.id == registry.activeId &&
        dirty &&
        !await _save(syncAfter: false)) {
      return;
    }
    try {
      workspace.cancelPendingWork();
      final wasActive = entry.id == registry.activeId;
      await registry.forget(entry);
      if (registry.entries.isEmpty) {
        _closeVault('Forgot ${entry.name}; add a vault to continue');
        await _dropVaultDatabase(entry);
        return;
      }
      if (wasActive) await _openVault(registry.active);
      await _dropVaultDatabase(entry);
      if (mounted) _rebuild(() => status = 'Forgot ${entry.name}; files kept');
    } catch (e) {
      if (mounted) _rebuild(() => status = 'Forget failed: $e');
    }
  }

  Future<void> _deleteVault(VaultEntry entry) async {
    final warned = await confirmDeleteVault(context, entry.name);
    if (!warned || !mounted) return;
    final typed = TextEditingController();
    final confirmed = await showConfirmDialog(
      context,
      title: 'Confirm permanent deletion',
      contentBuilder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Type ${entry.name} to delete this vault and every file in it.'),
          TextField(
            controller: typed,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Vault name'),
          ),
        ],
      ),
      confirmChanges: typed,
      canConfirm: () => typed.text == entry.name,
      confirmLabel: 'Delete permanently',
      destructive: true,
    );
    if (confirmed != true) return;

    final registry = vaultRegistry!;
    if (entry.id == registry.activeId &&
        dirty &&
        !await _save(syncAfter: false)) {
      return;
    }
    workspace.cancelPendingWork();
    try {
      final wasActive = registry.activeId == entry.id;
      await registry.delete(entry);
      if (shouldCreateDefaultReplacementVault(
        entriesEmpty: registry.entries.isEmpty,
      )) {
        final replacement = defaultVaultDirectory(
          await getApplicationDocumentsDirectory(),
        );
        await Vault(replacement).ensureCreated();
        final replacementEntry = await registry.add(replacement.path);
        await registry.select(replacementEntry);
      }
      if (registry.entries.isEmpty && Platform.isAndroid) {
        _closeVault('Choose a vault folder to continue');
        await _dropVaultDatabase(entry);
        await _open();
        return;
      }
      if (wasActive && registry.entries.isNotEmpty) {
        await _openVault(registry.active);
      }
      await _dropVaultDatabase(entry);
      if (mounted) {
        _rebuild(() => status = 'Deleted ${entry.name} and its files');
      }
    } catch (e) {
      if (mounted) {
        _rebuild(
          () => status = entry.storageKind == 'android-tree'
              ? 'Delete failed; use Android Files to delete ${entry.name}: $e'
              : 'Delete failed; vault kept: $e',
        );
      }
    }
  }
}
