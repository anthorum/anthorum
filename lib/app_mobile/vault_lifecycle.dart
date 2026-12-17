part of '../app_mobile.dart';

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
      final firstStart = await _settleAnthorumHome();
      await _unlockFolderSecrets();
      final registry = await VaultRegistry.load();
      vaultRegistry = registry;
      if (mounted) showLoadWarning(context, registry.loadWarning);
      workspace.deviceId = registry.deviceId;
      widget.onThemeModeChanged?.call(themeModeFromName(registry.themeMode));
      _batteryMode?.setting = BatteryModeSetting.parse(registry.batteryMode);
      if (Platform.isAndroid) {
        if (registry.entries.isEmpty) {
          if (!await _pickVault(closeCurrent: false)) {
            if (mounted) {
              _rebuild(() => status = 'Choose a vault folder to continue');
            }
            return;
          }
          if (!registry.onboardingComplete) await registry.completeOnboarding();
          return;
        } else if (vaultNeedsAndroidTreeMigration(registry.active)) {
          if (!await _migrateAndroidVault(registry.active)) {
            _closeVault('Choose a vault folder to continue');
            return;
          }
        }
      }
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
        }
        if (storage is AndroidTreeVaultStorage &&
            (!access || !await storage.exists(Vault.settingsPath))) {
          throw PlatformException(
            code: 'saf_access_lost',
            message: 'Vault folder access must be granted again',
          );
        }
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
      } on StateError {
        if (active.storageKind == 'android-tree') rethrow;
        var path = '${active.path}-v5';
        var suffix = 2;
        while (await Directory(path).exists()) {
          try {
            await Vault(Directory(path)).ensureCreated();
            break;
          } on StateError {
            path = '${active.path}-v5-${suffix++}';
          }
        }
        active = await registry.add(path);
        await registry.select(active);
      }
      if (firstStart.existingVault case final existing?) {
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
      if (firstStart.newVault) await _askVaultPurpose();
      if (!registry.onboardingComplete) await registry.completeOnboarding();
    } catch (e) {
      _closeVault('Open failed: $e', nextCloud: _activeRegistryEntry?.cloud);
    }
  }

  /// First start on a computer: asks where the Anthorum folder goes
  /// (docs/app-folders.md), or which existing vault to open. Nothing to ask
  /// once a folder is chosen, on phones, or in tests.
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

  Future<({bool newVault, String? existingVault})> _settleAnthorumHome() async {
    if (!AnthorumHome.homeChoicePending) {
      return (newVault: false, existingVault: null);
    }
    final choice = mounted ? await askAnthorumHome(context) : null;
    String? folder;
    String? existing;
    if (choice == 'choose') {
      final picked = await FilePicker.getDirectoryPath(
        dialogTitle: 'Choose where the Anthorum folder goes',
      );
      if (picked != null) {
        final name = picked.split(RegExp(r'[\\/]')).last;
        folder = name == 'Anthorum'
            ? picked
            : '$picked${Platform.pathSeparator}Anthorum';
      }
    } else if (choice == 'existing') {
      existing = await FilePicker.getDirectoryPath(
        dialogTitle: 'Choose vault folder',
      );
    }
    await settleAnthorumHome(folder);
    return (newVault: existing == null, existingVault: existing);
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
    await workspace.openVault(entry, trigger: trigger);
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
        primaryDestination = 0;
        mode = 'normal';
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
          await _askVaultPurpose();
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
    if (isNew) await _askVaultPurpose();
    return true;
  }

  /// A new vault asks what it is for (CX.6) and switches on that purpose's
  /// extensions. Closing the sheet keeps Journal only.
  Future<void> _askVaultPurpose() async {
    final vault = workspace.vault;
    if (!mounted || vault == null) return;
    // only a vault that was never used: an existing one keeps its extensions
    if (!await vaultIsFresh(vault.storage)) return;
    if (!mounted) return;
    final purpose = await askVaultPurpose(context) ?? 'journal';
    if (!identical(workspace.vault, vault)) return;
    try {
      await applyVaultPurpose(vault.storage, purpose);
      await workspace.reloadKindRegistry();
    } catch (error) {
      if (mounted) {
        _rebuild(() => status = 'Could not save the vault purpose: $error');
      }
    }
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
      await _askVaultPurpose();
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
          : 'This is not the existing Anthorum vault. Select its original folder.';
      if (!await chooseAgain(message)) return null;
    }
    return null;
  }

  Future<AndroidTreeSelection?> _requestAndroidVaultAccess() async {
    final allowed = await showConfirmDialog(
      context,
      title: 'Allow vault folder access',
      message:
          'Anthorum needs access to one folder to read and save your notes. '
          'An existing synced vault is usually where your sync app stores it. '
          'Android will open its folder picker. Choose your vault, then tap '
          '“Use this folder”. Anthorum cannot access other folders.',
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
    final warned = await showConfirmDialog(
      context,
      title: 'Delete vault and files?',
      message:
          'This permanently deletes all notes, pages, assets, metadata, and sync state in ${entry.name}. There is no recovery.',
      confirmLabel: 'Delete permanently',
      destructive: true,
    );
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
        await _pickVault(closeCurrent: false);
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
