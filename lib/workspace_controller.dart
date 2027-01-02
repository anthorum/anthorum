import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:anthorum_core/heal_pages.dart';
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        Mount,
        isProjectVault,
        encodeMounts,
        readMounts,
        UnreadableSettings,
        readSettingsMap,
        mountsSettingsPath,
        CompositeVaultStorage,
        runClusterStep,
        clusterNamesPath,
        clusterSnapshotPath,
        ClusterSnapshot,
        exportIcsCalendarNow,
        readGroupMe,
        readGroupSpace,
        loadTagSynonyms;
import 'package:anthorum_core/enrich.dart' show selfHealAutoEntities;
import 'package:anthorum_core/safe_file_name.dart';

import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/project_vault.dart' show ownVaultOf;
import 'package:anthorum_core/anthorum_core.dart'
    show
        Decision,
        HealEdit,
        HealLevel,
        HealLooks,
        HealOutcome,
        readSettingsMap,
        askForOutsideText,
        openPageCards,
        formatDetectorTier,
        healChecks,
        stoppedHealChecks,
        silenceHealCheck,
        recentHeals,
        loadDecisions,
        phoneMayHeal,
        HealRecord,
        HealRefused,
        appendHealRecords,
        applyHealRecord,
        declineHealRecord,
        detectHeal,
        healHost,
        readHealer,
        healExamples,
        healPreview,
        loadHealLedger,
        loadRedirects,
        undoHealRecord,
        writeHealRun,
        appendDecisions,
        loadOntology,
        loadShortCommands,
        readExtensionChoices,
        extensionsInferred,
        aiIsSetUp,
        aiSettingsFile,
        extensionSettingsPath,
        extensionsUsed,
        groupSpacePath,
        switchedExtensions,
        applyInferredExtensions,
        mountsSettingsPath,
        writeExtensionChoice,
        leftoverProblems,
        recordArrived,
        recordDeletion,
        redirectDecisionSource,
        sweepOpenCopies;

import 'bot_vault/decisions.dart' show checkBotManifest;
import 'calendar_feeds.dart';
import 'calendar_link.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'github/github_auth.dart';
import 'package:anthorum_ui/github_client.dart';
import 'github/github_outbox.dart';
import 'github/module_updates.dart';
import 'package:anthorum_ui/extension.dart';
import 'extensions.dart';
import 'favorites.dart' show FavoritesStore;
import 'play_build.dart';
import 'retrieval/hybrid_search.dart' show withRecentResults;
import 'retrieval/recent_writes.dart';
import 'settled_pages.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show ShareSpaceRecord, isSharedPath, markProgramWrite, readShareSpace;
import 'package:anthorum_core/anthorum_core.dart'
    show
        ModulePack,
        changeModuleRecord,
        listInstalledModules,
        moduleRecordPath,
        partOfTargets,
        partOfValue;
import 'github/mount_fetcher.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'live/live_session.dart';
import 'live/live_text.dart';
import 'package:anthorum_ui/kind_icons.dart';
import 'database/note_persistence.dart';
import 'database/revision_publisher.dart';
import 'database/anthorum_database.dart';
import 'diagnostics/startup_trace.dart';
import 'index_views.dart';
import 'package:anthorum_core/models.dart';
import 'nextcloud_sync/conflict_merge.dart';
import 'nextcloud_sync.dart';
import 'sync_review.dart';
import 'sync_notices.dart';
import 'sync_versions.dart';
import 'sync_when.dart';
import 'nextcloud_sync/conflict_choice.dart' show conflictText;
import 'nextcloud_sync/push_client.dart';
import 'nextcloud_sync/vault_hint.dart';
import 'package:anthorum_core/validation.dart';
import 'scanner.dart';
import 'package:anthorum_ui/settings_path.dart';
import 'package:anthorum_core/search_index.dart';
import 'task_scheduler.dart';
import 'unsaved_text.dart';
import 'anthorum_assets.dart';
import 'vault.dart';
import 'vault_lock.dart';
import 'vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'vault_watcher.dart';
import 'page_requests.dart';
import 'page_versions.dart' show keepTextFromOutside;
import 'typst_body_check.dart';
import 'vault_worker.dart';
import 'write_turns.dart';
import 'thesis/project_bibliography.dart';
import 'short_command_registry.dart';
import 'package:anthorum_core/values.dart';
import 'heal_card.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum/stay_awake.dart';

part 'workspace_heal.dart';
part 'workspace_note_rename.dart';
part 'workspace_note_merge.dart';
part 'workspace_sync.dart';
part 'workspace_index.dart';
part 'workspace_note_io.dart';
part 'workspace_vault_open.dart';
part 'workspace_mounts_calendar.dart';

class NoteDeletedException implements Exception {
  @override
  String toString() => 'this page was deleted';
}

class WorkspaceSyncNotConfigured implements Exception {
  const WorkspaceSyncNotConfigured();
}

class WorkspaceController extends ChangeNotifier {
  WorkspaceController({
    required this.taskScheduler,
    this.isComposing = _notComposing,
    this.inspector,
    Future<void> Function(Iterable<TaskRef>)? reconcileTasks,
    this.fetchFeed = fetchCalendarBody,
    this.database,
    this.databaseForVault,
    DateTime Function()? now,
    bool? useForegroundService,
    this.githubClientFactory,
    this.mountCacheDirectory,
    this.unsavedFolder,
    this.extensionInUse,
    this.onDevice = false,
  }) : _reconcileTasks = reconcileTasks ?? taskScheduler.reconcile,
       _now = now ?? DateTime.now,
       _useForegroundService = useForegroundService ?? Platform.isAndroid;

  /// The app a person runs: it watches the vault folder, looks for newer packs
  /// and does its upkeep by itself. A test turns on the one it needs.
  final bool onDevice;

  final Map<String, ModulePack> moduleUpdates = {};
  Future<FailedCheck?>? _moduleCheck;

  /// Asks GitHub for newer packs. An [automatic] check asks once in seven days
  /// for each pack; the button always asks. Returns what went wrong, if
  /// anything did.
  Future<FailedCheck?> checkModuleUpdates({bool automatic = false}) async {
    while (_moduleCheck != null) {
      final running = await _moduleCheck;
      if (automatic) return running;
    }
    return await (_moduleCheck = _checkModuleUpdates(
      automatic: automatic,
    ).whenComplete(() => _moduleCheck = null));
  }

  final GitHubClient Function(String?)? githubClientFactory;
  final Directory? mountCacheDirectory;

  /// Where [keepUnsaved] writes; the app's own folder when null.
  final Directory? unsavedFolder;

  /// Stands in for [AppExtension.inUse]. A vault that has not chosen yet
  /// turns an extension on that this device already uses, so a lab user keeps
  /// OpenLabTwin after the update that made it optional (EXT.3).
  final Future<bool> Function(AppExtension extension)? extensionInUse;

  /// The optional built-in extensions that are on in the open vault: switched
  /// on by hand, or without a choice and in use ([usedExtensions]).
  final enabledExtensions = ValueNotifier<Set<String>>(const {});

  /// What the open vault holds something for (SIM.4), switched off or not.
  Set<String> get usedExtensions => {
    ..._usedInPages,
    if (_aiSetUp) 'ai',
    if (_linksWait) ...const {'research', 'web'},
  };
  Set<String> _usedInPages = const {};
  bool _aiSetUp = false;
  bool _linksWait = false;

  /// What the open vault chose by hand, as last read.
  Map<String, bool> _extensionChoices = const {};

  /// Whether what makes the first content of [surface]'s extension is offered:
  /// before that content the extension itself does not show. Not once a person
  /// switched it off.
  bool mayStart(Surface surface) => switch (surface.owner) {
    null => true,
    final id => _extensionChoices[id] != false && extensionOffered(id),
  };

  /// Saved links that are no article yet: they already belong to Articles.
  set linksWait(bool value) {
    if (_linksWait == value) return;
    _linksWait = value;
    unawaited(_followContent());
  }

  /// Reads what the pages of [next] are for. Called for every new index.
  void _readUse(VaultIndex next) {
    final used = extensionsUsed(next.notes);
    if (setEquals(used, _usedInPages)) return;
    _usedInPages = used;
    // After the caller has shown the index itself.
    scheduleMicrotask(() => unawaited(_followContent()));
  }

  /// Shows an extension with its first content, and without a restart.
  Future<void> _followContent() async {
    final opened = vault;
    if (_disposed || opened == null) return;
    if (!identical(_extensionsOf, opened)) {
      // The choices are not read yet, or could not be: never show what may
      // have been switched off.
      return reloadKindRegistry();
    }
    _showExtensions();
    notifyListeners();
  }

  void _showExtensions() {
    final on = extensionsOn(_extensionChoices, used: usedExtensions);
    if (!setEquals(on, enabledExtensions.value)) enabledExtensions.value = on;
  }

  /// Whether [surface] shows in this vault: core always, an extension's
  /// entry only while that extension is on (CX.3).
  bool shows(Surface surface) => surface.shownWith(enabledExtensions.value);

  /// Whether GitHub shows where it is not used yet: the Developer extension.
  bool get githubTools => shows(Surface.boardGitHub);

  /// Turns [extension] on for a vault that has not chosen yet when this
  /// device already uses it (EXT.3).
  Future<void> _adoptExtension(
    AppExtension extension,
    Vault opened,
    int generation,
  ) async {
    try {
      if (!await (extensionInUse?.call(extension) ?? extension.inUse) ||
          !_owns(opened, generation) ||
          (await readExtensionChoices(
            opened.storage,
          )).containsKey(extension.id)) {
        return;
      }
      await setExtensionEnabled(extension.id, true);
    } catch (_) {
      // The switch on the Extensions page still works.
    }
  }

  /// Vault for which the one-time "what does it already use" check ran.
  Vault? _inferredFor;

  /// CX.2: a vault from before the core split keeps OpenLabTwin and Developer
  /// when its notes use them, once: nothing else turns these two on. Needs a
  /// non-empty index: an empty one (a new vault, or a first scan still
  /// running) decides nothing yet.
  Future<void> _inferExtensionsOnce(VaultIndex next) async {
    final opened = vault;
    if (opened == null || identical(_inferredFor, opened)) return;
    if (next.notes.isEmpty) return;
    _inferredFor = opened;
    try {
      final storage = opened.storage;
      if (await extensionsInferred(storage)) return;
      final found = {
        ...extensionsUsed(next.notes),
        if (await storage.exists(mountsSettingsPath)) 'dev',
      }.intersection(switchedExtensions);
      if (!identical(vault, opened)) return;
      await applyInferredExtensions(storage, found);
      if (!identical(vault, opened)) return;
      await reloadKindRegistry();
      notifyListeners();
    } catch (_) {
      // Tried again on the next open; Settings > Extensions still works.
      _inferredFor = null;
    }
  }

  /// Switches an optional built-in extension on or off by hand, for the whole
  /// vault: from then on what the vault holds no longer matters.
  Future<void> setExtensionEnabled(String id, bool enabled) async {
    final opened = vault;
    if (opened == null) return;
    await writeExtensionChoice(opened.storage, id, enabled);
    await reloadKindRegistry();
    notifyListeners();
  }

  MountFetcher? _mountFetcher;
  final _mountOperations = <String, Future<void>>{};

  String get _vaultKey =>
      sha1.convert(utf8.encode(entry!.id)).toString().substring(0, 12);
  Future<Directory> get mountCache async {
    final key = _vaultKey;
    final root =
        mountCacheDirectory ??
        Directory('${(await getApplicationSupportDirectory()).path}/mounts');
    // shortcut: old shared mount and outbox directories can be deleted later.
    return Directory('${root.path}/$key');
  }

  Future<GitHubOutbox> get githubOutbox async {
    final key = _vaultKey;
    final root =
        mountCacheDirectory?.parent ?? await getApplicationSupportDirectory();
    return GitHubOutbox(Directory('${root.path}/github-outbox/$key'));
  }

  Future<MountFetcher> get mountFetcher async {
    final existing = _mountFetcher;
    if (existing != null) return existing;
    final key = _vaultKey;
    final cache = await mountCache;
    final fetcher = MountFetcher(
      cache: cache,
      clientProvider: githubClient,
      reload: reloadMounts,
      outbox: GitHubOutbox(
        Directory('${cache.parent.parent.path}/github-outbox/$key'),
      ),
    );
    if (entry != null && _vaultKey == key) _mountFetcher ??= fetcher;
    return fetcher;
  }

  Future<GitHubClient> githubClient() async =>
      (githubClientFactory ?? GitHubClient.new)(await githubToken());
  List<GitHubOutboxEntry> githubConflicts = [];

  Future<void> loadGitHubConflicts() async {
    final opened = vault;
    final generation = _vaultGeneration;
    final conflicts = <GitHubOutboxEntry>[];
    final githubMounts = mounts.where((mount) => mount.source.kind == 'github');
    if (githubMounts.isNotEmpty) {
      final outbox = await githubOutbox;
      for (final mount in githubMounts.toList()) {
        conflicts.addAll(
          (await outbox.entriesFor(
            mount.id,
          )).where((entry) => entry.state == 'conflict'),
        );
      }
    }
    if (opened != null && _owns(opened, generation)) {
      githubConflicts = conflicts;
      notifyListeners();
    }
  }

  Future<bool> resolveGitHubConflict(
    GitHubOutboxEntry entry,
    String action,
  ) async {
    final mount = mounts.firstWhere((mount) => mount.id == entry.mountId);
    final outbox = await githubOutbox;
    final meta = File(
      '${(await mountCache).path}/${mountCacheName(mount)}/.tylog-mount.json',
    );
    await _withMountLock(mount.id, () async {
      if (action == 'keep-mine') {
        await outbox.keepMine(entry, await githubClient(), mount, meta);
      } else {
        await outbox.takeTheirs(entry, meta);
      }
    });
    await loadGitHubConflicts();
    final resolved = !(await outbox.entriesFor(
      mount.id,
    )).any((e) => e.id == entry.id);
    if (resolved) await reloadMounts();
    return resolved;
  }

  Timer? _githubPushTimer;
  Future<void>? _githubPushFlight;

  Future<void> pushPending() {
    if (_disposed || vault == null || _vaultOpens.isNotEmpty) {
      return Future.value();
    }
    return _githubPushFlight ??= _pushPending().whenComplete(() {
      _githubPushFlight = null;
    });
  }

  void pushPendingInBackground() {
    unawaited(
      pushPending().catchError((Object error) {
        if (!_disposed && vault != null) {
          status = failedLine('Could not push extensions', error);
          notifyListeners();
        }
      }),
    );
  }

  /// Fetches [mount] again. One that a person asked for throws when it fails.
  Future<void> refreshMount(Mount mount, {bool automatic = false}) async {
    final opened = vault;
    final generation = _vaultGeneration;
    try {
      await _withMountLock(mount.id, () async {
        if (opened == null || !_owns(opened, generation)) return;
        await (await mountFetcher).refresh(mount, automatic: automatic);
      });
    } catch (error) {
      if (opened != null && _owns(opened, generation)) {
        status = failedLine('Could not refresh ${mount.name}', error);
        notifyListeners();
      }
      if (!automatic) rethrow;
    }
  }

  final Future<String> Function(String) fetchFeed;
  List<FeedEvent> feedEvents = [];

  /// The secret link that shows this calendar to Google and Outlook; null
  /// while it is off (Settings > Calendars).
  CalendarLink? calendarLink;
  String? calendarLinkError;
  Timer? _calendarLinkTimer;
  Future<void> _calendarLinkTail = Future.value();
  Map<String, dynamic> _calendars = {};

  /// The list a person just changed, until the last save of it is done:
  /// Settings > Calendars opened again must not show an older list, because
  /// its next save would write that one.
  List<Object?>? _changedCalendars;
  Future<void> _calendarSaves = Future.value();

  /// How often the list was saved: a refresh from before keeps the new one.
  int _calendarSavesDone = 0;

  /// The list was not read since the vault opened: one saved now would take the
  /// place of every calendar in it.
  bool _calendarsUnread = true;

  /// The synced list was damaged when it was read, perhaps half written: this
  /// device shows its own then, which must not replace the synced one.
  bool _calendarsDamaged = false;
  Map<String, dynamic> get calendarSettings => {
    ..._calendars,
    if (_calendarsUnread) 'unread': true,
    'feeds': ?_changedCalendars,
  };
  Timer? _feedTimer;
  @visibleForTesting
  bool get feedsRefreshHourly => _feedTimer?.isActive ?? false;
  Future<void>? _feedFlight;
  Future<void> _settingsWriteTail = Future<void>.value();
  final Map<String, Future<String>> _eventCreates = {};
  final TaskScheduler taskScheduler;
  final bool Function() isComposing;
  final TypstInspector? inspector;

  /// Battery mode (phones, LSP.16b): index scans compile nothing and parse
  /// changed notes from source; a forced rebuild still compiles. Set by the
  /// app from [BatteryMode].
  bool syntaxOnlyScans = false;
  final Future<void> Function(Iterable<TaskRef>) _reconcileTasks;
  final DateTime Function() _now;
  final bool _useForegroundService;
  final Future<AnthorumDatabase?>? database;
  final Future<AnthorumDatabase?> Function(VaultEntry entry)? databaseForVault;

  Vault? vault;
  List<Mount> mounts = const [];
  Map<String, String> _mountPaths = const {};
  VaultEntry? entry;
  VaultIndex? index;

  String? note;

  /// Set when the open vault is a shared space (docs/sharing.md): the
  /// owner's files in it are read-only.
  ShareSpaceRecord? shareSpace;

  bool get noteIsShared =>
      note != null && shareSpace != null && isSharedPath(shareSpace!, note!);

  /// True when the open note cannot be edited: a read-only extension file or
  /// a file in a shared space that came from its owner.
  bool get noteIsExtension =>
      ((note?.startsWith('ext/') ?? false) && _pushMountFor(note!) == null) ||
      noteIsShared ||
      ownVault != null ||
      (note != null && groupReadOnly);

  /// Where the vault of a project that was moved out of the open one is on this
  /// device; null when it is not here.
  Future<String?> Function(String id)? projectVaultFolder;

  /// The open page stands for, or lies in, a project with a vault of its own:
  /// that vault's id and name, whether it is on this device and whether this
  /// is the project's own page.
  ({String id, String name, bool here, bool own})? get ownVault {
    final path = note;
    if (path == null) return null;
    final ref = index?.notesByPath[path];
    final id = path.startsWith('ext/')
        ? path.split('/')[1]
        : ref == null
        ? null
        : ownVaultOf(ref);
    if (id == null) return null;
    final mount = mounts
        .where((mount) => mount.id == id && isProjectVault(mount))
        .firstOrNull;
    if (mount == null && path.startsWith('ext/')) return null;
    return (
      id: id,
      name: mount?.name ?? ref!.title,
      here: _mountPaths.containsKey(id),
      own: !path.startsWith('ext/'),
    );
  }

  /// The owner of the open shared vault lets this person only read it.
  bool groupReadOnly = false;

  /// This device does not know whose it is, in a box where someone only reads:
  /// it came from a server, and no page is changed until the person says it.
  bool groupAsksWho = false;

  /// Whether this person only reads [opened], and whether that is so only
  /// because nobody said yet who they are.
  Future<({bool reads, bool asksWho})> _readsGroup(Vault opened) async {
    final space = await readGroupSpace(opened.storage);
    if (space == null) return (reads: false, asksWho: false);
    final me = await readGroupMe(opened.storage);
    final asksWho =
        me == null && space.people.any((p) => space.readsOnly(p.id));
    return (reads: asksWho || space.readsOnly(me), asksWho: asksWho);
  }

  /// Reads the role again while words typed here could not be saved.
  Timer? _roleAgain;

  /// Reads who may edit the open vault, after its list of people changed.
  Future<void> reloadGroupRole() async {
    final opened = vault;
    if (opened == null) return;
    final (:reads, :asksWho) = await _readsGroup(opened);
    if (!identical(vault, opened) ||
        reads == groupReadOnly && asksWho == groupAsksWho) {
      return;
    }
    // Words typed until now are saved while the page still takes them.
    // A save is also not done when typing went on during it.
    if (reads && !groupReadOnly) {
      flushEditor?.call();
      for (var tries = 0; dirty; tries++) {
        if (tries == 5 || tries > 0 && saveUnanswered) {
          _roleAgain?.cancel();
          _roleAgain = Timer(const Duration(seconds: 5), _lookAtRole);
          return;
        }
        await save();
        // The role can be given back meanwhile.
        final still = (await _readsGroup(opened)).reads;
        if (_disposed || !identical(vault, opened) || !still) return;
        flushEditor?.call();
      }
    }
    groupReadOnly = reads;
    groupAsksWho = asksWho;
    notifyListeners();
  }

  /// [reloadGroupRole] for who does not wait; a fault goes to the log.
  Future<void> _lookAtRole() async {
    try {
      await reloadGroupRole();
    } catch (error, stack) {
      unawaited(
        AppLog.instance?.record('read who is in the vault', error, stack),
      );
    }
  }

  String? get extensionName {
    if (groupReadOnly && note != null) return null;
    if (noteIsShared) {
      final owner = shareSpace!.owner;
      return owner.isEmpty
          ? 'shared · read-only'
          : 'shared by $owner · read-only';
    }
    if (!(note?.startsWith('ext/') ?? false)) return null;
    final id = note!.split('/')[1];
    return mounts.where((mount) => mount.id == id).firstOrNull?.name ?? id;
  }

  /// Why the open page takes no typing; null when it does.
  String? get readOnlyLine {
    // Said with a button of its own.
    if (ownVault != null) return null;
    if (groupReadOnly && note != null) {
      return groupAsksWho ? whoLine : readsOnlyLine;
    }
    final name = extensionName;
    // What someone shared is no extension of this person.
    return name == null || noteIsShared ? name : 'extension · $name';
  }

  /// What someone who only reads a shared vault is told on its pages.
  static const readsOnlyLine =
      'You can read this box. You can’t change its pages.';

  /// The same, until the person said who they are ([groupAsksWho]).
  static const whoLine =
      'To change pages, open About this box and say who you are.';

  String source = '';
  String status = 'Opening box...';
  bool dirty = false;

  /// Mirrors [dirty] so the title bar's "•" indicator can rebuild on its
  /// own without the whole screen (incl. the rich editor) rebuilding on
  /// every keystroke via the general [ChangeNotifier] channel.
  final ValueNotifier<bool> dirtyNotifier = ValueNotifier<bool>(false);

  void _tickSyncProgress() => syncProgressTick.notifyListeners();

  void _setDirty(bool value) {
    dirty = value;
    dirtyNotifier.value = value;
  }

  /// Fires once per sync-progress tick (see [syncNow]'s `onProgress`),
  /// separately from the general channel — a sync run can tick tens to
  /// hundreds of times and would otherwise force a full-screen rebuild
  /// on every file/stage transition.
  final ChangeNotifier syncProgressTick = ChangeNotifier();

  int editRevision = 0;
  int savedRevision = 0;

  /// The save of the open page that is being written ([save]).
  ({Vault vault, String path, int revision, String value, Future<void> write})?
  _runningSave;

  /// The file that a rename is deleting. A save of that page waits for it, or
  /// the old file would be there again.
  ({String path, Future<void> gone})? _leavingFile;
  int indexedRevision = 0;

  /// The exact text this controller last wrote to disk, and the note it
  /// belongs to. The post-sync divergence check uses it to tell "disk holds our
  /// own mid-sync autosave" (benign, even when the buffer has since moved on)
  /// apart from genuinely foreign disk content (a real conflict).
  ///
  /// Path-qualified because it is compared against one specific note's bytes.
  /// As a bare string it kept whatever note `save()` last wrote, so after the
  /// user switched notes it was answering a question about a different file —
  /// and a match then meant nothing at all.
  String? _lastSavedSource;

  /// What this controller read from or wrote to the file of the page being
  /// typed in. Any other text in it came from elsewhere.
  final _knownOnDisk = <String, Set<String>>{};
  String? _lastSavedPath;
  DateTime? lastEditAt;
  String helperSource = '';
  Map<String, Uint8List> typstPackageFiles = const {};

  /// Counts the syncs that changed the favorites.
  int favoritesRevision = 0;
  bool typstPackagesReady = true;
  String bibliographySource = '';
  String zoteroBibSource = '';

  /// Each Typst project's `references.bib`, by vault path.
  Map<String, String> projectBibSources = const {};

  /// Whether the references of a project could not be read at the opening.
  bool projectBibsUnread = false;

  /// Reading recents/progress merged from every device's
  /// `_system/reading/<deviceId>.json` (newest openedAt wins per path).
  List<RecentNote> mergedReading = const [];

  /// Increments on every index assignment. The invalidation key for everything
  /// derived from the index — see [_retainIndex]. Distinct from
  /// [indexedRevision], which tracks *editor* revisions, not index content.
  int indexRevision = 0;

  /// After the index was changed: every view of it is worked out again.
  void _indexChanged() {
    indexRevision++;
    index?.viewsChanged();
  }

  /// Community assignment for the current index, or null until the first one
  /// finishes. Computed once per index in a background isolate rather than per
  /// build: it is O(promoted tags²) and the shell rebuilds on every notify.
  CommunityMap? communities;

  /// Link resolver for the current index, rebuilt once per index. O(n), so it
  /// stays on the main thread — it just must not run on every frame.
  LinkResolver? linkResolver;

  /// Calendar items for the current index, derived once per index.
  ///
  /// [VaultIndex.calendar] walks every note twice, allocates an item per daily,
  /// per date ref and per due task, then sorts — 20-40 ms on a 6,200-note
  /// vault. It used to run inside the shell's `build()`, guarded only by "a
  /// daily note is open", which is the state the app launches in, so it re-ran
  /// on every autosave, sync tick and tab tap. Same reasoning as
  /// [linkResolver]: cheap once per index, ruinous per frame.
  List<CalendarItem> calendar = const [];

  /// Which days carry a journal file and which are only referenced. Walks
  /// [calendar], so it is derived alongside it rather than per build.
  ({Set<String> daily, Set<String> refs}) calendarDayMarks = (
    daily: <String>{},
    refs: <String>{},
  );

  int _derivedRevision = -1;
  int? _derivingRevision;

  /// The isolate in [refreshDerived] can land after the controller is gone —
  /// closing a vault, or a hot restart. Notifying then throws.
  bool _disposed = false;

  // Every open/close starts a new ownership epoch. Async I/O may finish after
  // a vault switch; only the epoch that started it may publish its result.
  int _vaultGeneration = 0;
  bool _autoClusterStarted = false;
  @visibleForTesting
  late bool autoCluster = onDevice && isDesktopPlatform;
  // Read at vault open and after a recluster, never per edit: refreshDerived
  // runs on every change and must not do file I/O.
  Map<String, List<String>>? _clusterSnapshot;

  /// Cluster label -> member tags from `_system/clusters/snapshot.json`.
  Map<String, List<String>>? get clusterSnapshot => _clusterSnapshot;

  /// Cluster label -> user-chosen display name from `_system/clusters/names.json`.
  Map<String, String> get clusterNames => _clusterNames;
  Map<String, String> _clusterNames = const {};

  bool _owns(Vault opened, int generation) =>
      !_disposed && identical(vault, opened) && _vaultGeneration == generation;

  /// Indexing and sync are async and deliberately unawaited, so a vault close,
  /// a hot restart or a test teardown can land between an await and the notify
  /// that follows it. [_disposed] already existed for that hazard in
  /// [refreshDerived]; enforcing it here covers every path instead of forty call
  /// sites. Nothing is lost — a disposed controller has no listeners left.
  @override
  void notifyListeners() {
    if (_disposed) return;
    _followLive();
    super.notifyListeners();
  }

  LivePeers? _livePeers;
  LiveSession? _live;

  /// Typing together in the open note, while there is a way to other devices.
  LiveSession? get live => _live;

  /// Set while P2P runs for the open vault and the app is in front.
  LivePeers? get livePeers => _livePeers;
  set livePeers(LivePeers? next) {
    if (identical(next, _livePeers)) return;
    _closeLive();
    _livePeers = _disposed ? null : next;
    _followLive();
  }

  /// Makes the editor hand over what it still holds back, by [edit].
  void Function()? flushEditor;

  /// Leaves the open page, which another device deleted or moved, for the
  /// path it has now, if it was only renamed. Null: it stays, empty.
  void Function(String path, String? movedTo)? onPageGone;

  /// A sync brought another list of the people of the open shared vault.
  void Function()? onGroupChanged;

  /// Closes the open page [path] when its file is gone and nothing was typed.
  /// An empty page in its place would be written there as a new one.
  /// False when it stays.
  Future<bool> _leaveGone(Vault opened, int generation, String path) async {
    final leave = onPageGone;
    if (leave == null || note != path) return false;
    flushEditor?.call();
    if (dirty) return false;
    final movedTo = await _movedTo(opened, path, source);
    // Something else is open by now, which nobody may empty.
    if (!_owns(opened, generation) || note != path) return true;
    flushEditor?.call();
    if (dirty) return false;
    note = null;
    source = '';
    _followLive();
    leave(path, movedTo);
    return true;
  }

  /// Where the page [path], last seen as [text], is after a rename elsewhere:
  /// a page beside it, new here, with the same id in its header.
  Future<String?> _movedTo(Vault opened, String path, String text) async {
    final id = scanNote(path, text).id;
    // A page without an id of its own is named after its file.
    final slash = path.lastIndexOf('/');
    if (slash < 0 || id != scanNote('notes/another name.typ', text).id) {
      return null;
    }
    try {
      for (final entry in await opened.storage.list(
        path: path.substring(0, slash),
      )) {
        final other = entry.path;
        if (entry.isDirectory ||
            other == path ||
            !other.endsWith('.typ') ||
            index?.notesByPath[other] != null) {
          continue;
        }
        final found = await opened.storage.readText(other);
        if (scanNote(other, found).id == id) return other;
      }
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('look for a moved page', error, stack));
    }
    return null;
  }

  /// Shows a change another device made to the open note.
  void Function(LiveTextChange change)? onLiveChange;

  /// Typing together in the open note stopped.
  void Function()? onLiveStopped;

  void _closeLive() {
    final session = _live;
    if (session == null) return;
    session.close();
    _live = null;
    _livePeers?.disconnect();
  }

  /// One session for the note in the editor. Every change of the note or of
  /// its text ends in [notifyListeners] or [edit].
  void _followLive() {
    final peers = _livePeers;
    final path = note;
    if (peers == null ||
        path == null ||
        !identical(peers.vault, vault) ||
        !path.endsWith('.typ') ||
        noteIsExtension) {
      _closeLive();
      return;
    }
    if (_live case final session? when session.note == path) {
      session.textChanged(source);
      return;
    }
    _live?.close();
    _live = LiveSession(
      note: path,
      text: source,
      link: peers.link,
      onChange: (change) {
        edit(change.text);
        onLiveChange?.call(change);
      },
      onStopped: () => onLiveStopped?.call(),
      flush: () {
        // Only into its own note: another one may be opening.
        if (note != path) return;
        // A sync sets the text some time before it tells the listeners.
        _live?.textChanged(source);
        flushEditor?.call();
      },
      refresh: () async {
        if (note == path) await applyExternalChanges({path});
      },
      sync: () async {
        if (dirty && note == path) await save(syncAfter: false);
        await peers.sync();
      },
    );
    unawaited(peers.connect());
  }

  /// While [path] is typed in together: whether [disk], the text of its file,
  /// is one the editor already went past. A file that went away meanwhile does
  /// not empty the editor either.
  bool _liveOwns(String path, String? disk) {
    final session = _live;
    if (session == null || session.note != path || session.peers.isEmpty) {
      return false;
    }
    return disk == null ||
        (_knownOnDisk[path]?.contains(disk) ?? false) ||
        session.had(disk);
  }

  /// Waits for a pause in typing together with [peerId]. Until both devices
  /// have saved, their files differ and a sync would call that a conflict.
  Future<bool> _liveSettled(String? peerId) async {
    for (var i = 0; i < 40; i++) {
      final edited = lastEditAt;
      if (!(_live?.peers.contains(peerId) ?? false) ||
          edited == null ||
          (!dirty && _now().difference(edited) >= const Duration(seconds: 2))) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (_disposed) return false;
    }
    return false;
  }

  /// Refreshes [communities] for the current index.
  ///
  /// Cheap to call repeatedly: it returns immediately once the current
  /// revision has been derived. Fire-and-forget — callers do not await it, and
  /// the UI renders with the previous (or null) values until it lands.
  ///
  /// [linkResolver] is *not* built here — it is built wherever the index is
  /// published ([_retainIndex] and [openVault]), because its consumers run inside
  /// build and cannot wait for a fire-and-forget pass to land.
  Future<void> refreshDerived() async {
    final revision = indexRevision;
    final current = index;
    if (_disposed ||
        current == null ||
        _derivedRevision == revision ||
        _derivingRevision == revision) {
      return;
    }
    _derivingRevision = revision;
    final CommunityMap next;
    final snapshot = _clusterSnapshot;
    try {
      if (snapshot != null) {
        next = await compute(communitiesFromSnapshotIsolate, (
          current,
          snapshot,
        ));
      } else {
        final worker = _worker;
        next = worker == null
            ? await compute(computeCommunitiesIsolate, current)
            : (await worker.communities()) ??
                  await compute(computeCommunitiesIsolate, current);
      }
    } catch (_) {
      return; // Derived state is an optimization; the UI degrades to null.
    } finally {
      if (_derivingRevision == revision) _derivingRevision = null;
    }
    // A newer index landed while the isolate was working — its own
    // refreshDerived call owns the result now, so drop this one.
    if (_disposed || indexRevision != revision || index == null) return;
    // Other groups were read meanwhile.
    if (!identical(snapshot, _clusterSnapshot)) return refreshDerived();
    communities = next;
    _derivedRevision = revision;
    notifyListeners();
  }

  /// This install's [VaultRegistry.deviceId], set once the registry loads.
  /// Names the index donor this device publishes and the one it must not read
  /// back as a peer's. Null before the registry is available — the rebuild
  /// then just stays local.
  String? deviceId;
  NextcloudConfig? cloud;

  /// This device's P2P name and node id, written into the vault's Nextcloud
  /// hint so a paired device can say which device reaches the server.
  ({String name, String? nodeId}) Function()? thisDevice;
  PkmsSearchIndex searchIndex = PkmsSearchIndex.empty();
  bool searchReady = false;
  int searchRevision = 0;

  /// What was written since the last scan, so Search finds it at once.
  final recentWrites = RecentWrites();

  /// [RecentWrites.stamp] when the running (or last) scan began.
  int _scanStamp = 0;
  PkmsValidationReport? validation;
  SyncResult? lastSync;
  List<SyncConflict> _conflictRecords = const [];

  /// The questions for the person. One that a paired device can still answer
  /// is not among them.
  List<SyncConflict> get syncConflicts => [
    for (final conflict in _conflictRecords)
      if (conflict.asks()) conflict,
  ];

  /// Pages that differ from the server while a paired device can still say
  /// which text is the later one. Not questions yet, but not synced either.
  int get pagesWaiting =>
      _conflictRecords.where((conflict) => !conflict.asks()).length;

  /// What the latest sync settled without a question, to say it once.
  List<SettledPage> settledPages = const [];
  set syncConflicts(List<SyncConflict> records) => _conflictRecords = records;

  /// Big syncs that wait until the person has seen what they would do.
  List<SyncReview> syncReviews = const [];

  DateTime? lastSyncAt;

  /// Keeps [lastSyncAt] in the list of vaults.
  void Function(String vaultId, DateTime at)? onCloudSynced;

  /// When the open vault last synced with Nextcloud; null without one.
  DateTime? get cloudSyncedAt => cloud?.isReady ?? false ? lastSyncAt : null;

  /// Per paired peer (node id): the last sync failure.
  final peerSyncErrors = <String, String>{};

  /// Opens the way to a paired device so a conflict it took part in can be
  /// resolved: the device's sync config, or null when it is not reachable. A
  /// null [peerId] (a record written before peer conflicts were tagged) asks
  /// for the only paired device, if there is exactly one. Set while P2P runs.
  Future<NextcloudConfig?> Function(String? peerId)? peerConfigFor;
  DateTime? lastPollAt;
  String? syncError;

  /// How long a conflict resolve waits for a running sync to release the
  /// vault lock before giving up (background syncs run back to back).
  Duration resolveLockWait = const Duration(minutes: 2);
  bool syncing = false;
  bool _acquiringSyncLock = false;
  String? syncStage;
  bool? storageHealthy;
  bool rebuilding = false;
  bool cancelRebuild = false;
  double? rebuildProgress;
  final Stopwatch _rebuildProgressClock = Stopwatch();

  /// Owns the vault's indexing work on its own isolate. Null while no vault is
  /// open, and null for the whole lifetime of a controller built with an
  /// explicit [inspector] — see [_useWorker].
  VaultWorkerClient? _worker;
  Future<VaultWorkerClient?>? _workerRestart;
  (Vault, DateTime)? _arrivalsRecorded;

  /// The open vault whose database was checked for an old copy of the pages.
  Vault? _pageCopyRemoval;
  @visibleForTesting
  VaultWorkerClient? get worker => _worker;

  /// Tests supply a fake [inspector], which cannot cross an isolate boundary,
  /// and some also override the storage in [openVault]; both keep the original
  /// in-process path. Production supplies neither.
  bool get _useWorker => inspector == null;

  /// Mutual exclusion for the scan, whichever path runs it. [rebuilding] can't
  /// serve: it drives the progress UI, and a background [refreshIndex] must not
  /// light that up. Two concurrent scans would race on `index.json` (and the
  /// worker is single-flight by design).
  bool _indexing = false;
  bool _indexPending = false;
  bool _indexFailed = false;

  /// Nothing is known yet: a vault is opening, or waits for its first scan.
  bool get awaitingIndex =>
      (vault != null || _indexPending) && index == null && !_indexFailed;

  bool get indexing =>
      _indexPending ||
      rebuilding ||
      _indexing ||
      (vault != null && index == null && !_indexFailed);

  /// A scan asked for while one was already running. Coalesced rather than
  /// dropped — see [_scan].
  bool _rescanQueued = false;

  /// Completes when the running [_scan] (including its queued repeats) exits,
  /// so a coalesced caller can await real results instead of stale state.
  Future<void>? _activeScan;

  Timer? _autosave;

  Timer? _autosaveLatest;
  Timer? _cloudAutosave;
  @visibleForTesting
  static Duration cloudAutosaveInterval = const Duration(minutes: 2);

  /// Edits to GitHub pages go out together, this long after the last one.
  @visibleForTesting
  static Duration githubPushDelay = const Duration(seconds: 30);
  DateTime? _lastAutosaveSyncAt;
  DateTime? _firstTransientFailureAt;
  int _transientFailures = 0;
  Timer? _cloudPoll;
  NextcloudPushClient? _pushClient;
  Timer? _pushDebounce;
  final Map<String, Future<bool>> _noteMutations = {};
  final Map<String, int> _noteMutationVersions = {};
  Future<void>? _mutationRefreshFuture;
  int _mutationBatchDepth = 0;
  bool _mutationBatchDirty = false;

  /// Runs [body], whose note mutations then share one index refresh at the
  /// end instead of a full scan each (Create page over 100 notes, W72.2).
  Future<T> batchMutations<T>(Future<T> Function() body) async {
    _mutationBatchDepth++;
    try {
      return await body();
    } finally {
      if (--_mutationBatchDepth == 0 && _mutationBatchDirty) {
        _mutationBatchDirty = false;
        unawaited(_queueMutationRefresh());
      }
    }
  }

  DateTime? _lastForegroundNotice;
  String? _pollConfigKey;
  bool _pollBlocked = false;
  DateTime? _pollNextAt;
  int _pollFailures = 0;
  bool _pollInFlight = false;
  DateTime? _lastUnchangedProbeAt;
  int? _foregroundGeneration;

  Directory? get localDirectory =>
      entry != null && entry!.storageKind != 'android-tree'
      ? Directory(entry!.path)
      : null;

  bool get hasSyncConflicts => syncConflicts.isNotEmpty;

  /// Exposed for tests only, to verify [startCloudPolling]/[stopCloudPolling]
  /// actually toggle the background poll timer.
  @visibleForTesting
  bool get hasActiveCloudPoll => _cloudPoll?.isActive ?? false;

  bool get editingRecently {
    if (dirty) return true;
    // IMEs can retain a composing range after typing stops. Saved text is
    // safe to sync once the same ten-second edit debounce has elapsed.
    final edited = lastEditAt;
    return edited != null &&
        _now().difference(edited) < const Duration(seconds: 10);
  }

  Future<void> flushSearch() async {
    final opened = vault;
    final worker = _worker;
    if (worker != null) {
      await worker.flushSearch();
    } else if (opened != null) {
      await _activeScan;
      await opened.maintenance.flushIndex();
      await opened.maintenance.flushSearch();
    }
  }

  void close(String message, {NextcloudConfig? nextCloud}) =>
      _close(message, nextCloud: nextCloud);

  final Set<Future<void>> _vaultOpens = {};

  Future<void> openVault(
    VaultEntry next, {
    String? trigger,
    VaultStorage? storage,
  }) {
    if (_disposed) return Future.value();
    late final Future<void> flight;
    flight = _openVault(
      next,
      trigger: trigger,
      storage: storage,
    ).whenComplete(() => _vaultOpens.remove(flight));
    _vaultOpens.add(flight);
    return flight;
  }

  void edit(String value) {
    if (noteIsExtension || note == null) return;
    if (note case final path? when !dirty) {
      (_knownOnDisk[path] ??= {}).add(source);
    }
    source = value;
    editRevision++;
    lastEditAt = _now();
    final becameDirty = !dirty;
    _setDirty(true);
    if (becameDirty) status = 'Autosave pending...';
    _autosave?.cancel();
    _autosave = Timer(const Duration(milliseconds: 400), save);
    // Typing without a pause is saved too: a kill gives no warning, and it
    // takes all that is only in memory.
    _autosaveLatest ??= Timer(const Duration(seconds: 2), save);
    if (_live case final session? when session.note == note) {
      session.textChanged(value);
    }
  }

  Future<bool> save({bool syncAfter = true}) => _save(syncAfter: syncAfter);

  /// How long a refused save waits for its next try.
  @visibleForTesting
  Duration saveRetry = const Duration(seconds: 20);

  /// How long a folder may take for the save of a page before the person hears
  /// of it, and before the next vault opens without it.
  Duration leavingSaveLimit = const Duration(seconds: 10);

  final _saveLimits = <Timer>{};

  /// [write], or a [TimeoutException] after [leavingSaveLimit]. A closed
  /// workspace waits without a limit: nobody is left to hear of it.
  Future<void> _withinSaveLimit(Future<void> write) {
    if (_disposed) return write;
    final result = Completer<void>();
    late final Timer limit;
    limit = Timer(leavingSaveLimit, () {
      _saveLimits.remove(limit);
      if (!result.isCompleted) {
        result.completeError(
          TimeoutException('The folder does not answer', leavingSaveLimit),
        );
      }
    });
    _saveLimits.add(limit);
    void ended() {
      limit.cancel();
      _saveLimits.remove(limit);
    }

    write.then(
      (_) {
        ended();
        if (!result.isCompleted) result.complete();
      },
      onError: (Object error, StackTrace stack) {
        ended();
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    return result.future;
  }

  /// The folder did not answer the last save within [leavingSaveLimit]. Its
  /// write goes on.
  bool saveUnanswered = false;

  /// The texts of saves that did not end yet.
  final _ownWrites = <({Vault vault, String path, Set<String> texts})>[];

  UnsavedTextStore? _unsaved;
  @visibleForTesting
  set unsavedStore(UnsavedTextStore value) => _unsaved = value;
  int? _unsavedRevision;

  /// Kept texts on their way back, and those of mounted repositories.
  Future<void>? _textBack;
  Future<void>? _mountedTextBack;

  /// Call this when the app goes out of view, before the save: it may be
  /// closed before the vault takes the text. The next start brings it back.
  ///
  /// False when there is text that could not be kept.
  bool keepUnsaved() {
    final path = note;
    final vaultId = entry?.id;
    if (!dirty || path == null || vaultId == null || noteIsExtension) {
      return true;
    }
    try {
      _unsaved?.keep(vaultId, (
        path: path,
        text: _textToSave(path),
        known: [
          ...?_knownOnDisk[path],
          // Of this opening only: the page was not made from an earlier one's.
          for (final own in _ownWrites)
            if (own.path == path && identical(own.vault, vault)) ...own.texts,
        ],
      ));
      _unsavedRevision = editRevision;
      return _unsaved != null;
    } on FileSystemException {
      // The save goes on as usual.
      return false;
    }
  }

  Future<String> materializeEvent(String path) {
    final event = feedEvents.where((e) => e.path == path).firstOrNull;
    if (event == null) return Future.value(path);
    return _eventCreates.putIfAbsent(
      path,
      () =>
          createPage(event.title, kind: 'event', event: event).whenComplete(() {
            _eventCreates.remove(path);
          }),
    );
  }

  /// Asks the enrich worker to draft [note] from public sources; the draft
  /// comes back through Incoming ("Fill info").
  Future<void> requestFill(NoteRef note) async {
    final opened = vault;
    if (opened == null) return;
    await _writeFillRequest(opened, note.id, note.path);
  }

  Future<void> _writeFillRequest(Vault opened, String id, String path) async {
    await opened.storage.createDirectory('_system/enrich/fill/requests');
    await opened.storage.writeText(
      _fillRequestPath(id),
      '${jsonEncode({'note': path, 'requested_at': DateTime.now().toUtc().toIso8601String()})}\n',
    );
  }

  String _fillRequestPath(String noteId) {
    var id = noteId.replaceAll(RegExp(r'[^\w.-]'), '_');
    // Two ids in another script would give one name: the hash keeps them apart.
    if (id != noteId) {
      id += '-${sha1.convert(utf8.encode(noteId)).toString().substring(0, 8)}';
    }
    return '_system/enrich/fill/requests/$id.json';
  }

  /// How long a calendar change waits before it goes to the secret link.
  @visibleForTesting
  Duration calendarLinkDelay = const Duration(seconds: 30);

  /// Makes the secret link, or ends it and deletes its file. Throws when the
  /// server refuses; the link is then as it was. False when the link ended but
  /// its file could not be deleted. [forget] only takes a link that this
  /// Nextcloud account can't end off this device: it goes on working.
  Future<bool> setCalendarLink(bool on, {bool forget = false}) =>
      _setCalendarLink(on, forget: forget);

  /// Own events and dated tasks as .ics text; null while there is no index.
  Future<String?> ownCalendar() async => switch ((vault, index)) {
    (final opened?, final current?) => _ownCalendar(opened, current),
    _ => null,
  };

  /// Saves the list of calendars at once, one save after the other, so the
  /// last change is the one that stays. Then fetches them: a server that does
  /// not answer holds up neither this save nor the next.
  ///
  /// `before` is the list the person changed: what a sync brought since stays.
  Future<void> configureCalendars(Map<String, dynamic> config) {
    final opened = vault;
    if (opened == null) return Future.value();
    final generation = _vaultGeneration;
    if (config['unread'] == true || _calendarsDamaged) {
      return _readCalendars().then(
        (_) => throw const FileSystemException('The calendars were not read'),
      );
    }
    final feeds = config['feeds'] as List? ?? const [];
    final before = config['before'] as List?;
    _changedCalendars = feeds;
    final save = _calendarSaves.then((_) async {
      if (!_owns(opened, generation)) return;
      // The list syncs with the vault; downloaded bodies stay on this device.
      var saved = feeds;
      await _writeSettings(opened, (settings) async {
        final previous = settings['calendars'] as Map?;
        saved = await _writeSharedCalendars(opened, feeds, before);
        settings['calendars'] = {
          if (previous?['cache'] != null) 'cache': previous!['cache'],
        };
      });
      if (!_owns(opened, generation)) return;
      _calendarSavesDone++;
      // Known without the refresh below, which may fail.
      _calendars = {
        ..._calendars,
        'feeds': _calendarFeeds({'feeds': saved}),
      };
      _calendarsUnread = false;
      if (identical(_changedCalendars, feeds)) _changedCalendars = null;
      notifyListeners();
    });
    _calendarSaves = save.then((_) {}, onError: (_, _) {});
    return save
        .then((_) async {
          // A refresh under way still works with the list from before.
          await _feedFlight;
          if (!_owns(opened, generation)) return;
          await refreshCalendarFeeds(force: true);
        })
        .whenComplete(() {
          if (identical(_changedCalendars, feeds)) _changedCalendars = null;
        });
  }

  /// Ends when the list is read; the calendars themselves come later.
  Future<void> _readCalendars() async {
    final read = Completer<void>();
    void heard() {
      if (!_calendarsUnread && !read.isCompleted) read.complete();
    }

    addListener(heard);
    try {
      await Future.any([refreshCalendarFeeds(), read.future]);
    } finally {
      if (!_disposed) removeListener(heard);
    }
  }

  Future<void> reloadKindRegistry() async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return;
    await loadHelperName(opened.storage);
    if (!_owns(opened, generation)) return;
    try {
      // First: menus show an extension's entries by it, and the kinds of a
      // big vault take seconds to read.
      Map<String, bool>? choices;
      Object? unread;
      try {
        choices = await readExtensionChoices(opened.storage, orThrow: true);
      } catch (error) {
        unread = error; // The kinds of pages don't wait for it.
      }
      if (!_owns(opened, generation)) return;
      if (choices != null) {
        _extensionChoices = choices;
        _extensionsOf = opened;
        _showExtensions();
        await _readAiSetUp(opened);
        if (!_owns(opened, generation)) return;
        _showExtensions();
      }
      final domains = (await loadOntology(opened.storage)).domains;
      final registry = await readKindsWithOntology(
        opened.storage,
        domains: domains,
      );
      for (final extension in appExtensions) {
        if (choices != null &&
            extensionOffered(extension.id) &&
            !choices.containsKey(extension.id)) {
          // In the background: a keychain read must not hold up the registry.
          unawaited(_adoptExtension(extension, opened, generation));
        }
      }
      final commands = await loadShortCommands(opened.storage);
      if (_owns(opened, generation)) {
        ontologyDomains.value = domains;
        kindRegistry.value = registry;
        shortCommandRegistry.value = commands;
      }
      if (unread != null) throw unread;
    } catch (error) {
      if (!_owns(opened, generation)) return;
      // Those of the vault before are not this one's.
      if (!identical(_extensionsOf, opened)) {
        _extensionChoices = const {};
        enabledExtensions.value = const {};
      }
      status = failedLine('Could not read the kinds of pages', error);
      notifyListeners();
    }
  }

  /// Whether the AI settings of [opened] name a server or a model.
  Future<void> _readAiSetUp(Vault opened) async {
    try {
      final path = await settingsPathFor(opened.storage, aiSettingsFile);
      final set = aiIsSetUp(await readSettingsMap(opened.storage, path));
      if (identical(vault, opened)) _aiSetUp = set;
    } catch (error, stack) {
      // What was known stays.
      unawaited(AppLog.instance?.record('read the AI settings', error, stack));
    }
  }

  /// The vault whose choices [enabledExtensions] holds.
  Vault? _extensionsOf;

  String? _mountWarning;

  /// Extensions that could not be loaded, kept until the next mount reload;
  /// unlike [status], a later index pass cannot overwrite it.
  String? get mountWarning => _mountWarning;
  int _mountLoadGeneration = 0;

  Future<void> addMount(Mount mount) async {
    await _writeMounts((mounts) {
      if (mounts.any((item) => item.id == mount.id)) {
        throw ArgumentError('Extension ID already exists: ${mount.id}');
      }
      return [...mounts, mount];
    });
  }

  Future<void> removeMount(String id) async {
    await _writeMounts(
      (mounts) => mounts.where((mount) => mount.id != id).toList(),
    );
  }

  Future<void> setMountPush(Mount mount, bool push) => _writeMounts(
    (mounts) => [
      for (final item in mounts)
        if (item.id == mount.id)
          Mount(
            id: item.id,
            name: item.name,
            source: item.source,
            push: push,
            extra: item.extra,
          )
        else
          item,
    ],
  );

  Future<void> reloadMounts({bool rescan = true}) =>
      _reloadMounts(rescan: rescan);

  Future<void> configureKind(
    String kind, {
    required String icon,
    required String label,
  }) async {
    if (!kindIconPalette.containsKey(icon)) {
      throw ArgumentError.value(icon, 'icon');
    }
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return;
    await writeKindRegistryEntry(
      opened.storage,
      kind,
      icon: icon,
      label: label,
    );
    final path = await settingsPathFor(opened.storage, kindsSyncPath);
    if (path == kindsSyncPath) {
      opened.restoreWriteMarkers(path, stale: false, pendingSync: true);
      if (_owns(opened, generation)) queueCloudSync();
    }
    await reloadKindRegistry();
  }

  static const calendarsSyncPath = '_system/settings/calendars.json';

  Future<void> refreshCalendarFeeds({bool force = false}) {
    final generation = _vaultGeneration;
    return _feedFlight ??= _refreshCalendarFeeds(force).whenComplete(() {
      if (generation == _vaultGeneration) _feedFlight = null;
    });
  }

  /// Creates a page and records its initial source in the durable database.
  /// Existing pages are returned untouched unless [exclusive] selects a free path.
  Future<String> createPage(
    String title, {
    String kind = 'note',
    String? id,
    String? template,
    FeedEvent? event,
    bool exclusive = false,
    Set<String>? knownIds,
    DateTime? now,
  }) => _createPage(
    title,
    kind: kind,
    id: id,
    template: template,
    event: event,
    exclusive: exclusive,
    knownIds: knownIds,
    now: now,
  );

  /// The indexed path equal to [path] ignoring case. SAF and Nextcloud are
  /// case-sensitive, so `lighting.typ` beside `Lighting.typ` syncs fine there
  /// and clashes on a case-insensitive Mac.
  String? _indexedCaseVariant(String path) {
    final lower = path.toLowerCase();
    for (final note in index?.notes ?? const <NoteRef>[]) {
      if (note.path.toLowerCase() == lower) return note.path;
    }
    return null;
  }

  /// Opens an existing match or creates a page, for callers that just open it.
  Future<({String path, bool existed})> openOrCreatePage(
    String title, {
    String kind = 'note',
    String? id,
    String? template,
    Set<String>? knownIds,
  }) async {
    final existing = findExistingPage(index?.notes ?? const [], title);
    if (existing != null) return (path: existing.path, existed: true);
    final safe = safeNoteFileName(title.trim());
    final path = '${pageFolder(kind)}/$safe.typ';
    final variant = _indexedCaseVariant(path);
    if (variant != null) return (path: variant, existed: true);
    final existed = await vault?.storage.exists(path) ?? false;
    final created = await createPage(
      title,
      kind: kind,
      id: id,
      template: template,
      knownIds: knownIds,
    );
    return (path: created, existed: existed);
  }

  /// Ids of notes created this session mapped to their path. The link
  /// resolver lags a just-created note until the background rescan lands, so a
  /// chip tapped in that window would otherwise offer to create it again.
  final recentNotePaths = <String, String>{};

  /// Opens today's journal without writing until the first edit.
  Future<String> ensureTodayNote([DateTime? day]) async {
    final opened = vault;
    if (opened == null) throw StateError('No box is open');
    return opened.todayNote(day ?? _now());
  }

  /// Persists a file materialized by an import whose path was previously
  /// absent. A failed database write leaves it pending for re-indexing.
  Future<void> persistCreatedNote(String path) async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) throw StateError('No box is open');
    if (!await opened.storage.exists(path)) {
      throw StateError('Created note is missing: $path');
    }
    if (!_owns(opened, generation)) throw StateError('Box changed');
    await _persistCreatedNote(opened, generation, path);
  }

  /// [mutateNote] for something that is added once and holds [mark]. True also
  /// when it stands in the open page and the save is still to come, which the
  /// status line says: added again it would be there twice.
  Future<bool> addToNote(
    String path,
    String mark,
    String Function(String current) transform,
  ) async =>
      await mutateNote(path, transform) ||
      note == path && source.contains(mark);

  /// Applies one metadata/body transform without racing the editor or another
  /// writer for the same path. Open notes use the latest buffer; closed notes
  /// read and rewrite disk in order.
  ///
  /// [program]: the name of what writes by itself, with no person taking part.
  /// Sync then asks nobody about this text ([markProgramWrite]).
  Future<bool> mutateNote(
    String path,
    String Function(String current) transform, {
    String? program,
  }) {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return Future<bool>.value(false);
    _noteMutationVersions[path] = (_noteMutationVersions[path] ?? 0) + 1;
    return _queueNoteMutation(
      path,
      () => _mutateNote(opened, generation, path, transform, program),
      change: true,
    );
  }

  Future<void> _renameTail = Future<void>.value();

  /// The page a link with an unknown [target] means: a similar name, else a
  /// name the page had before a rename.
  Future<NoteRef?> existingPage(String target) async {
    final notes = index?.notes ?? const [];
    final similar = findExistingPage(notes, target);
    final opened = vault;
    if (similar != null || opened == null) return similar;
    final id = (await loadRedirects(opened.storage))[target.trim()] ?? '';
    if (id.isEmpty) return null;
    return notes.where((note) => note.id == id).firstOrNull;
  }

  Future<RenameNoteResult> renameNote(String path, String newTitle) {
    final operation = _renameTail.then((_) => _renameNote(path, newTitle));
    _renameTail = operation.then<void>((_) {});
    return operation;
  }

  /// Runs after the first index pass of an opened vault, in turn with the
  /// renames of this start.
  Future<void> _finishLeftRenames(Vault opened, int generation) => _renameTail =
      _renameTail.then((_) => _finishRenamedLinks(opened, generation));

  Future<DuplicateMergePreview> previewDuplicateMerge(
    String survivor,
    String loser,
  ) => _previewDuplicateMerge(survivor, loser);

  Future<void> mergeDuplicate(DuplicateMergePreview preview) =>
      _mergeDuplicate(preview);

  /// False when nothing was deleted; with [over] also when the page has other
  /// text by now.
  Future<bool> deleteNote(String path, {String? over}) {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return Future<bool>.value(false);
    _noteMutationVersions[path] = (_noteMutationVersions[path] ?? 0) + 1;
    return _queueNoteMutation(path, () async {
      if (!_owns(opened, generation) ||
          note == path ||
          path.startsWith('ext/')) {
        return false;
      }
      var id = index?.notesByPath[path]?.id;
      String? source;
      try {
        source = await opened.readText(path);
        id ??= scanNote(path, source).id;
      } catch (_) {}
      try {
        await _persistNote(opened, path, null, over: over);
      } on _WrittenMeanwhile {
        return false;
      }
      if (!_owns(opened, generation)) return false;
      opened.markLocallyWritten(path);
      // Out of the lists now: the scan that finds it gone takes over half a
      // minute in a very large vault.
      final current = index;
      if (current != null && _dropNotes(current, [path])) {
        _indexChanged();
        notifyListeners();
      }
      if (id != null && id.isNotEmpty) {
        await _appendDecisions(opened, [
          Decision(
            at: DateTime.now().toIso8601String(),
            device: deviceId ?? 'unknown',
            item: id,
            source: redirectDecisionSource,
            action: 'accepted',
            target: '',
            context: 'delete',
          ),
        ]);
      }
      if (source != null) {
        // Tells agents and other devices that it is deleted, not missing.
        await _recordDeletion(opened, path, source);
      }
      _queueMutationRefresh();
      queueCloudSync();
      return true;
    });
  }

  /// Without this receipt other devices take the page for one that has not
  /// arrived, so a failed write is tried again.
  Future<void> _recordDeletion(Vault opened, String path, String source) async {
    for (var left = 2; ; left--) {
      try {
        return await recordDeletion(
          opened.storage,
          path: path,
          source: source,
          device: deviceId ?? 'unknown',
        );
      } catch (error, stack) {
        if (left == 0) {
          await AppLog.instance?.record('deletion-receipt', error, stack);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  /// Tier-2 cards the user can act on, and the fixes applied by the healer in the last 30 days (newest first).
  /// [refused] is the reason when the index is degraded: only the cards of single
  /// pages ([openPageCards]) are there then.
  Future<({List<HealCard> cards, List<HealRecord> recent, String? refused})>
  loadHealCards({DateTime? now}) => _loadHealCards(now);
  Future<HealOutcome> acceptHealCard(HealCard card, {DateTime? now}) =>
      _acceptHealCards([card], now);

  /// One yes to the same repair in many places. Not done when one of them
  /// could not be made; the others stay.
  Future<HealOutcome> acceptHealCards(List<HealCard> cards, {DateTime? now}) =>
      _acceptHealCards(cards, now);
  Future<void> declineHealCards(List<HealCard> cards, {DateTime? now}) =>
      _declineHealCards(cards, 'rejected', now);
  Future<void> laterHealCards(List<HealCard> cards, {DateTime? now}) =>
      _declineHealCards(cards, 'ignored', now);

  /// "Never ask this here": the kind [detector] ends for this vault.
  Future<void> neverAskHeal(String detector, {DateTime? now}) =>
      _neverAskHeal(detector, now);

  /// Something learned was forgotten or put back: every suggestion that was
  /// worked out for the current index is worked out again.
  void lessonsChanged() {
    _indexChanged();
    notifyListeners();
  }

  Future<HealOutcome> undoHealFix(HealRecord record, {DateTime? now}) =>
      _undoHealFix(record, now);

  /// Who this device is to the healer: a computer's host name, a phone's
  /// device id (every phone calls itself "localhost").
  String? get healerHost => isPhoneHealer ? deviceId : healHost();
  static final isPhoneHealer = Platform.isAndroid || Platform.isIOS;

  /// This device's name for people, set with [deviceId].
  String? deviceName;

  /// On the vault's healer, applies the automatic repairs now, at most once per
  /// 15 minutes; returns how many were applied. Any other device returns 0. A
  /// phone runs only the checks that read the note itself, and takes the job
  /// when nobody was chosen ([phoneMayHeal]).
  Future<int> healTier1IfDue({DateTime? now, String? host, bool? phone}) =>
      _healTier1IfDue(now, host, phone);

  DateTime? _lastHealRunAt;
  Timer? _pageCheckTimer;
  DateTime? _pageChecksPausedUntil;
  final _healLooks = Expando<HealLooks>();

  /// Reads a note without returning bytes made stale by an overlapping
  /// metadata mutation.
  Future<String> readNote(String path) async =>
      (await readNoteSnapshot(path)).source;

  Future<({String source, int mutationVersion, int editRevision})>
  readNoteSnapshot(String path) async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) throw StateError('No box is open');
    final requestedRevision = editRevision;
    // Text kept from a closed app comes back first: a page opened before it
    // would write its older text over it.
    await (path.startsWith('ext/') ? _mountedTextBack : _textBack);
    if (!_owns(opened, generation)) throw StateError('Box changed');
    while (true) {
      final version = _noteMutationVersions[path] ?? 0;
      final pending = _noteMutations[path];
      if (pending != null) {
        try {
          await pending;
        } catch (_) {
          // The caller still needs the last bytes that reached storage.
        }
        if (!_owns(opened, generation)) throw StateError('Box changed');
        continue;
      }
      // Locked read on purpose: an unlocked one can land in a sync write's
      // rename window and load an empty template over a real note.
      final value = await opened.readText(path);
      if (!_owns(opened, generation)) throw StateError('Box changed');
      if (emptyDailyTemplate(path) != null && !hasNoteHeader(value)) {
        await _queueNoteMutation(path, () async {
          if (!_owns(opened, generation)) throw StateError('Box changed');
          final current = await opened.readText(path);
          if (!hasNoteHeader(current)) {
            try {
              await _persistNote(
                opened,
                path,
                '${emptyDailyTemplate(path)}$current',
                over: current,
              );
            } on _WrittenMeanwhile {
              // Read again below.
            }
          }
          return true;
        });
        continue;
      }
      if (version == (_noteMutationVersions[path] ?? 0) &&
          _noteMutations[path] == null) {
        return (
          source: value,
          mutationVersion: version,
          editRevision: requestedRevision,
        );
      }
    }
  }

  bool adoptNoteRead(
    String path,
    ({String source, int mutationVersion, int editRevision}) snapshot,
  ) {
    // Even an autosaved edit must survive a read requested before that edit,
    // and so must the word that the keyboard still holds.
    flushEditor?.call();
    if (snapshot.editRevision != editRevision ||
        snapshot.mutationVersion != (_noteMutationVersions[path] ?? 0) ||
        _noteMutations[path] != null) {
      return false;
    }
    replaceNote(path, snapshot.source);
    return true;
  }

  /// The last write of each page, of every vault that was open: one that hangs
  /// in its folder holds back the pages of no other.
  final _noteWritesOf = <String?, Map<String, Future<void>>>{};
  Map<String, Future<void>> get _noteWrites =>
      _noteWritesOf[entry?.id] ??= <String, Future<void>>{};

  Future<void> waitForMutationRefresh() async {
    final refresh = _mutationRefreshFuture;
    if (refresh != null) await refresh;
  }

  /// Tasks that [showWrittenTasks] put into this index. The next scan brings
  /// a new index, with the same tasks read in full.
  List<TaskRef>? _shownIn;
  List<TaskRef> _openingTasks = [];
  List<TaskRef> get todayTasks => index?.tasks ?? _openingTasks;
  final _shownTasks = <String>{};

  /// Shows the new tasks of a page that was just written, before the scan that
  /// finds them: that one takes over a minute in a very large vault. Of the
  /// tasks the scan knew, those that were ticked, moved to another day or
  /// started since are shown as written; the others stay as they are.
  void showWrittenTasks(String path, String source) {
    final current = todayTasks;
    if (!identical(current, _shownIn)) {
      _shownIn = current;
      _shownTasks.clear();
    }
    final written = tasksInSource(path, source);
    if (written.isEmpty && _shownTasks.isEmpty) return;
    final updated = _updateKnownTasks(current, path, written);
    final known = {
      for (final task in current)
        if (task.notePath == path && !_shownTasks.contains(task.id)) task.id,
    };
    final fresh = [
      for (final task in written)
        if (!known.contains(task.id)) task,
    ];
    final before = [
      for (final task in current)
        if (task.notePath == path && _shownTasks.contains(task.id)) task,
    ];
    if (fresh.isEmpty && before.isEmpty) {
      if (updated) {
        _indexChanged();
        notifyListeners();
      }
      return;
    }
    try {
      current
        ..removeWhere(before.contains)
        ..addAll(fresh);
    } on UnsupportedError {
      return; // an index without a list of its own: the scan brings one
    }
    _shownTasks
      ..removeAll(before.map((task) => task.id))
      ..addAll(fresh.map((task) => task.id));
    _indexChanged();
    notifyListeners();
  }

  /// Puts the state in [written] into the tasks of [path] that a scan found,
  /// each in its place; true when one changed.
  bool _updateKnownTasks(
    List<TaskRef> current,
    String path,
    List<TaskRef> written,
  ) {
    final byId = <String, TaskRef?>{};
    for (final task in written) {
      // Two tasks with one id can't be told apart: the scan reports them.
      byId.update(task.id, (_) => null, ifAbsent: () => task);
    }
    Object state(TaskRef task) => (
      task.status,
      task.due,
      task.scheduled,
      task.completed.length,
      task.clocked.length,
      task.runningClock?.start,
    );
    var changed = false;
    try {
      for (var i = 0; i < current.length; i++) {
        final task = current[i];
        if (task.notePath != path || _shownTasks.contains(task.id)) continue;
        final now = byId[task.id];
        if (now == null || state(now) == state(task)) continue;
        current[i] = now;
        changed = true;
      }
    } on UnsupportedError {
      return changed; // an index without a list of its own
    }
    return changed;
  }

  /// Indexes again, for a failed index and for "Try again" on pages that are
  /// kept from the engine.
  Future<void> readAgain(List<PkmsProblem> problems) async {
    await vault?.retryPageReads([
      for (final problem in problems)
        if (problem.code == 'metadata-query-skipped') problem.subject,
    ]);
    await refreshIndex(always: true);
  }

  /// [always] runs the scan even when the editor-revision guard says nothing
  /// was saved — for vault mutations the editor never sees (imports, deletes,
  /// bulk repairs). It does *not* disable the mtime+size scan cache: an
  /// unchanged note must never be re-compiled just because some other note
  /// changed. `Vault.saveNote` tracks its own writes, so nothing is missed.
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {
    final opened = vault;
    if (opened == null || (!always && indexedRevision >= savedRevision)) return;
    final generation = _vaultGeneration;
    await _scan(opened, generation: generation, updateStatus: updateStatus);
    if (updateStatus && _owns(opened, generation) && _mountWarning != null) {
      status = _mountWarning!;
      notifyListeners();
    }
    if (updateStatus && onDevice) {
      unawaited(healTier1IfDue().then<void>((_) {}, onError: (_, _) {}));
    }
  }

  VaultWatcher? _vaultWatcher;

  /// Desktop apps watch the vault folder so notes written by other tools
  /// show up while the window stays in front. Off in widget tests, which
  /// open many short-lived vaults; a test that needs it turns it on.
  late bool watchVaultFolder = onDevice;

  void _startVaultWatch(Vault opened, VaultStorage storage, int generation) {
    _stopVaultWatch();
    if (!watchVaultFolder || storage is! LocalVaultStorage) return;
    _vaultWatcher = VaultWatcher.start(
      Directory(storage.syncIdentity),
      (paths) => _owns(opened, generation)
          ? applyExternalChanges(paths)
          : Future<void>.value(),
    );
  }

  void _stopVaultWatch() {
    final watcher = _vaultWatcher;
    _vaultWatcher = null;
    if (watcher != null) unawaited(watcher.close());
  }

  /// Whether the vault folder is being watched (tests).
  @visibleForTesting
  bool get watchingVault => _vaultWatcher != null;

  PageRequests? _pageRequests;

  /// Carries out what `anthorum rename-page` and `join-pages` ask for.
  void _startPageRequests(Vault opened, VaultStorage storage, int generation) {
    if (!_owns(opened, generation) || storage is! LocalVaultStorage) return;
    _pageRequests?.close();
    _pageRequests = PageRequests(Directory(storage.syncIdentity), (
      current: () => _owns(opened, generation),
      refresh: () => refreshIndex(always: true),
      index: () => index,
      readOnly: () => reloadGroupRole().then((_) => groupReadOnly),
      rename: (path, title) async {
        final result = await renameNote(path, title);
        return (
          ok: result.succeeded,
          message: result.message,
          path: result.path,
        );
      },
      join: (keep, remove) async {
        flushEditor?.call();
        await mergeDuplicate(await previewDuplicateMerge(keep, remove));
      },
    ))..start(watch: _vaultWatcher != null);
  }

  /// Takes in notes another tool created, edited, moved or deleted: the open
  /// note reloads when it changed on disk and has no unsaved edits, and the
  /// incremental scan re-indexes the rest so lists, links and search follow.
  /// The app's own autosaves come back through the watcher too; they match
  /// the editor and cost nothing.
  Future<void> applyExternalChanges(Set<String> paths) async {
    final opened = vault;
    if (opened == null || paths.isEmpty) return;
    final generation = _vaultGeneration;
    var foreign = paths;
    final open = note;
    if (open != null && paths.contains(open)) {
      String? disk;
      if (await opened.storage.exists(open)) {
        try {
          disk = await opened.storage.readText(open);
        } on FileSystemException {
          // Deleted between the look and the reading.
          if (await opened.storage.exists(open)) rethrow;
        }
      }
      if (!_owns(opened, generation)) return;
      final own =
          disk == source ||
          (open == _lastSavedPath && disk == _lastSavedSource) ||
          _liveOwns(open, disk);
      // What the editor still holds back makes the page dirty: it is not
      // replaced then, and its save keeps both texts.
      if (!own) flushEditor?.call();
      if (own) {
        foreign = {...paths}..remove(open);
      } else if (disk == null) {
        if (emptyDailyTemplate(open) == null) {
          // A rename of the app's own moves the page on, and a folder that is
          // out of reach has deleted nothing.
          await _noteWrites[open];
          final gone =
              !await opened.storage.exists(open) &&
              await opened.storage.exists(Vault.settingsPath);
          if (!_owns(opened, generation)) return;
          if (gone) await _leaveGone(opened, generation, open);
          if (!_owns(opened, generation)) return;
        }
      } else if (note == open && !dirty) {
        source = disk;
        _lastSavedSource = disk;
        _lastSavedPath = open;
        notifyListeners();
      }
    }
    if (foreign.isEmpty) return;
    await scanWhenRested();
  }

  /// [applyExternalChanges] for a file the app itself put back. An older copy
  /// can equal the last save, which must not count as the editor's own text.
  Future<void> applyRestored(String path) {
    if (path == _lastSavedPath) _lastSavedPath = null;
    return applyExternalChanges({path});
  }

  DateTime? _lastFocusScan;

  /// Picks up notes other tools wrote to the vault folder (agents, the
  /// article pipeline, Finder) when the app comes back to the front: the
  /// incremental scan, at most once per [minInterval].
  Future<void> refreshOnFocus({
    DateTime? now,
    Duration minInterval = const Duration(minutes: 1),
  }) {
    final at = now ?? DateTime.now();
    final last = _lastFocusScan;
    if (last != null && at.difference(last) < minInterval) {
      return Future.value();
    }
    _lastFocusScan = at;
    return refreshIndex(always: true, updateStatus: false);
  }

  /// [force] discards the scan cache and re-compiles every note — the manual
  /// escape hatch for a suspected-bad index, not the routine path.
  Future<void> rebuildIndex({bool force = false}) async {
    final opened = vault;
    if (opened == null) return;
    final generation = _vaultGeneration;
    if (rebuilding || _indexing) {
      cancelRebuild = true;
      _worker?.cancel();
      return;
    }
    rebuilding = true;
    _rebuildProgressClock.stop();
    cancelRebuild = false;
    rebuildProgress = 0;
    status = 'Rebuilding index...';
    notifyListeners();
    try {
      await _scan(
        opened,
        generation: generation,
        force: force,
        showProgress: true,
      );
      if (_owns(opened, generation) && _mountWarning != null) {
        status = _mountWarning!;
      }
    } finally {
      if (_owns(opened, generation)) {
        rebuilding = false;
        rebuildProgress = null;
        notifyListeners();
      }
    }
  }

  /// Duration of the last index pass, and when it ended ([scanWhenRested]).
  @visibleForTesting
  Duration lastScanTook = Duration.zero;
  DateTime? _lastScanEndedAt;
  Timer? _pacedScan;
  bool _restedScanAsked = false;
  bool _restedScanRan = false;

  /// The index pass for changes that came from elsewhere (a poll, a paired
  /// device, another program writing in the folder).
  ///
  /// A pass walks the whole vault. On a large one (14-25 s for 14,500 notes)
  /// with notes arriving all day, one pass followed the other and kept a core
  /// busy for good. These passes rest four times as long as the last one took,
  /// at most [longestScanRest]. A pass under two seconds needs no rest, and
  /// the user's own unindexed edits never wait.
  Future<void> scanWhenRested() async {
    if (_disposed || vault == null) return;
    if (indexedRevision >= savedRevision) {
      if (_indexing) {
        _restedScanAsked = true;
        return;
      }
      if (_pacedScan != null) return;
      final ended = _lastScanEndedAt;
      // The pass of the start is not one of these: after it, the first change
      // from elsewhere shows at once.
      if (!_restedScanRan) {
        _restedScanRan = true;
      } else if (ended != null && lastScanTook >= const Duration(seconds: 2)) {
        final rest = lastScanTook * 4;
        final wait =
            (rest > longestScanRest ? longestScanRest : rest) -
            _now().difference(ended);
        if (wait > Duration.zero) {
          _pacedScan = Timer(wait, () {
            _pacedScan = null;
            unawaited(_scanAndHeal());
          });
          return;
        }
      }
    }
    await _scanAndHeal();
  }

  /// An app left open sees only changes from elsewhere, and while it is open
  /// `anthorum heal --apply` stands back: the repairs are up to it.
  Future<void> _scanAndHeal() async {
    await refreshIndex(always: true, updateStatus: false);
    if (onDevice) {
      unawaited(healTier1IfDue().then<void>((_) {}, onError: (_, _) {}));
    }
  }

  static const longestScanRest = Duration(minutes: 2);

  /// Index passes run since this controller opened a vault (tests).
  @visibleForTesting
  int scanPasses = 0;

  void queueCloudSync() {
    if (_disposed || _copyingVault) return;
    _cloudAutosave?.cancel();
    final edited = lastEditAt;
    final elapsed = edited == null ? Duration.zero : _now().difference(edited);
    var remaining = const Duration(seconds: 3) - elapsed;
    final previous = _lastAutosaveSyncAt;
    if (previous != null && !(vault?.hasPendingSyncWrites ?? false)) {
      final throttled = cloudAutosaveInterval - _now().difference(previous);
      if (throttled > remaining) remaining = throttled;
    }
    _cloudAutosave = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      _runIdleMaintenance,
    );
  }

  void startCloudPolling() {
    if (_disposed || _copyingVault) return;
    stopCloudPolling();
    // Nextcloud Desktop moves the files; the app still publishes and ingests
    // entity revisions, and that vault usually has no in-app account at all.
    final local = localDirectory;
    if (local != null && isNextcloudManagedVault(local)) {
      final opened = vault;
      if (opened != null) {
        unawaited(_syncDesktopRevisions(opened, _vaultGeneration));
      }
      _cloudPoll = Timer.periodic(const Duration(seconds: 60), (_) {
        final current = vault;
        if (current == null || syncing || _copyingVault) return;
        unawaited(_syncDesktopRevisions(current, _vaultGeneration));
      });
      return;
    }
    if (!(cloud?.isReady ?? false)) return;
    // Not while sync waits: it holds a connection open.
    if (!SyncWhen.instance.holds(entry?.id)) {
      _pushClient = NextcloudPushClient(
        cloud!,
        onFilesChanged: () {
          _pushDebounce?.cancel();
          _pushDebounce = Timer(
            const Duration(seconds: 1),
            () => unawaited(pollTick(remoteChanged: true)),
          );
        },
      )..start();
    }
    _cloudPoll = Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(pollTick()),
    );
  }

  /// Stops the background cloud poll, e.g. while the app is backgrounded.
  void stopCloudPolling() {
    _cloudPoll?.cancel();
    _pushDebounce?.cancel();
    _pushClient?.close();
    _pushClient = null;
  }

  /// Sync got its time or its network, or lost it ([SyncWhen]).
  void followSyncWhen() {
    if (!(_cloudPoll?.isActive ?? false)) return;
    startCloudPolling();
    unawaited(pollTick());
  }

  Future<void> pollOnResume() async {
    final now = _now();
    if ([lastSyncAt, lastPollAt].any(
      (at) => at != null && now.difference(at) < const Duration(seconds: 60),
    )) {
      return;
    }
    await pollTick();
  }

  /// One 20s poll tick's worth of work. Exposed (not just called from the
  /// [Timer] in [startCloudPolling]) so tests can drive it directly instead
  /// of waiting on a real 20-second timer.
  Future<void> pollTick({bool remoteChanged = false}) =>
      _pollTick(remoteChanged: remoteChanged);

  /// [outside], a text of the open page from elsewhere that the page no longer
  /// holds in full, goes to the conflict screen beside the page's text.
  Future<void> keepOutsideText(String outside) async {
    final opened = vault;
    final path = note;
    if (opened == null || path == null) return;
    Future<void> keep() => createSyncConflict(
      opened,
      path,
      localBytes: utf8.encode(source),
      remoteBytes: utf8.encode(outside),
      local: true,
    );
    // First the copy: once the page is saved it is the only one, and the app
    // can be stopped at any moment.
    await keep();
    await save();
    if (await opened.storage.readText(path) == outside) {
      throw FileSystemException('The page could not be saved', path);
    }
    final conflicts = await _conflictsWith(opened, path, outside, keep);
    if (!identical(vault, opened)) return;
    syncConflicts = conflicts;
    notifyListeners();
  }

  /// Re-reads conflict records from disk and refreshes [syncConflicts].
  /// Used to clear a phantom in-memory conflict that self-heal already
  /// resolved on disk (see [startCloudPolling]), and to keep the sync
  /// dashboard in sync with disk state when it opens.
  Future<void> refreshSyncConflicts() async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return;
    final conflicts = await loadSyncConflicts(opened);
    final reviews = await waitingSyncReviews(opened.storage);
    if (!_owns(opened, generation)) return;
    syncConflicts = conflicts;
    syncReviews = reviews;
    notifyListeners();
  }

  /// Records what the person chose for a big sync; the caller starts the sync.
  /// False when the list is another one by now.
  Future<bool> answerBigSync(SyncReview review, SyncReviewAnswer answer) async {
    final opened = vault;
    if (opened == null) return false;
    final taken = await answerSyncReview(opened.storage, review, answer);
    await refreshSyncConflicts();
    return taken;
  }

  /// Rebuilds [mergedReading] from every `_system/reading/*.json` device
  /// file in the vault: union of all recents, newest openedAt wins per path.
  /// Corrupt or unreadable files are skipped — reading state is best-effort.
  Future<void> reloadReadingState({Vault? opened, int? generation}) async {
    opened ??= vault;
    generation ??= _vaultGeneration;
    if (opened == null) return;
    final byPath = <String, RecentNote>{};
    List<VaultStorageEntry> files;
    try {
      files = await opened.storage.exists('_system/reading')
          ? await opened.storage.list(path: '_system/reading')
          : const [];
    } catch (_) {
      return; // What was read before stays.
    }
    for (final file in files) {
      if (file.isDirectory || !file.path.endsWith('.json')) continue;
      try {
        final json =
            jsonDecode(await opened.storage.readText(file.path))
                as Map<String, Object?>;
        for (final item in json['recent'] as List? ?? const []) {
          final recent = RecentNote.tryParse(item);
          if (recent == null) continue;
          byPath[recent.path] = byPath[recent.path]?.merge(recent) ?? recent;
        }
      } catch (_) {
        // Skip this device file; the rest still merge.
      }
    }
    if (!_owns(opened, generation)) return;
    mergedReading = byPath.values.toList()
      ..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    notifyListeners();
  }

  final Set<Future<bool>> _syncFlights = {};

  int _revisionFileGeneration = -1;
  // v2: files read before AU.9 may hold envelopes that were applied out of
  // order and wrongly marked as forks; reading them all once more repairs
  // the head.
  static const _seenRevisionsKey = 'seen-revision-files-v2';
  final Map<String, (int, int)> _seenRevisionFiles = {};

  Future<bool> syncNow({
    String trigger = 'manual',
    NextcloudConfig? configOverride,
    InitialSyncMode? initialMode,
    bool remoteChanged = false,
  }) {
    startupMark('sync-start', {'trigger': trigger});
    if (_disposed) {
      startupMark('sync-done', {'trigger': trigger, 'ok': false});
      final opened = vault;
      if (opened != null) flushStartupTraceWhenReady(opened);
      return Future.value(false);
    }
    final opened = vault;
    var ok = false;
    late final Future<bool> flight;
    flight =
        StayAwake.during(
              'Syncing',
              () => _syncNow(
                trigger: trigger,
                configOverride: configOverride,
                initialMode: initialMode,
                remoteChanged: remoteChanged,
              ),
            )
            .then((result) {
              ok = result;
              return result;
            })
            .whenComplete(() {
              _syncFlights.remove(flight);
              startupMark('sync-done', {'trigger': trigger, 'ok': ok});
              if (opened != null) flushStartupTraceWhenReady(opened);
            });
    _syncFlights.add(flight);
    return flight;
  }

  /// Applies one choice to every pending conflict, reindexing once at the end
  /// rather than once per record.
  ///
  /// Returns how many resolved. A conflict that can't be settled stays pending
  /// and the batch goes on, unless what stopped it will stop the next one too
  /// ([_resolveBlocked]). [syncError] then says why the first one failed.
  Future<int> resolveAllConflicts(SyncConflictResolution resolution) async {
    var resolved = 0;
    String? firstError;
    for (final conflict in [...syncConflicts]) {
      // Re-check against the live list before acting. Every iteration reloads
      // syncConflicts from disk, and that reload self-heals — so a record
      // captured in the snapshot above may already be gone, and resolving it
      // would apply the user's choice to a path that no longer disagrees, or
      // to a *new* record for the same path holding content they never saw.
      // Counting it would then report work that did not happen.
      if (!syncConflicts.any((live) => live.id == conflict.id)) continue;
      // The per-conflict result, not the shared syncError slot. syncNow clears
      // that slot as it starts and a concurrent poll can set it, so reading it
      // here attributed unrelated failures to the batch — and a resolve that
      // returned early without setting it let the batch report "Resolved N"
      // with nothing resolved at all.
      _resolveBlocked = false;
      if (await resolveConflict(conflict, resolution, reindex: false)) {
        resolved++;
        continue;
      }
      firstError ??= syncError;
      if (_resolveBlocked) break;
    }
    if (firstError != null) {
      // A later one that worked cleared it.
      syncError = firstError;
      notifyListeners();
    }
    unawaited(refreshIndex(updateStatus: false, always: true));
    return resolved;
  }

  /// Whether the last resolve failed for a reason that holds for every conflict
  /// (no server, a rejected login, a running sync), not for that one file.
  bool _resolveBlocked = false;

  /// Returns whether the conflict was resolved. Callers that batch must use
  /// this rather than inspecting [syncError], which is shared with sync.
  Future<bool> resolveConflict(
    SyncConflict conflict,
    SyncConflictResolution resolution, {
    String? mergedText,
    List<int>? shown,
    ShownCopy? here,
    bool reindex = true,
  }) => _resolveConflict(
    conflict,
    resolution,
    mergedText: mergedText,
    shown: shown,
    here: here,
    reindex: reindex,
  );

  Future<bool>? _storageProbe;

  /// Two probes at once would delete the test file under each other and report
  /// a healthy folder as unavailable, so callers share one.
  Future<bool> probeStorage() => _storageProbe ??= _probeStorage().whenComplete(
    () => _storageProbe = null,
  );

  Future<bool> _probeStorage() async {
    final opened = vault;
    final storage = opened?.storage;
    if (storage == null) return false;
    const path = '.anthorum/.storage-health';
    try {
      await storage.writeText(path, 'ok');
      final valid = await storage.readText(path) == 'ok';
      await storage.delete(path);
      if (identical(vault, opened)) storageHealthy = valid;
      return valid;
    } catch (_) {
      try {
        await storage.delete(path);
      } catch (_) {}
      if (identical(vault, opened)) storageHealthy = false;
      return false;
    }
  }

  void updateStatus(String value) {
    status = value;
    notifyListeners();
  }

  bool _copyingVault = false;

  Future<void> pauseForVaultCopy() async {
    _copyingVault = true;
    cancelPendingWork();
    stopCloudPolling();
    while (syncing || _acquiringSyncLock || _pollInFlight) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await _activeScan;
    await Future.wait([
      for (final write in _noteWrites.values) write,
      for (final mutation in _noteMutations.values) mutation.then((_) {}),
      ?_mutationRefreshFuture,
    ]).timeout(const Duration(minutes: 1));
    await flushSearch();
  }

  void resumeAfterVaultCopy() {
    _copyingVault = false;
    startCloudPolling();
  }

  void cancelPendingWork() => _cancelTimers();

  void replaceNote(String path, String value) {
    final closingNote = note != null && note != path;
    note = path;
    source = value;
    _setDirty(false);
    savedRevision = editRevision;
    notifyListeners();
    if (closingNote && (cloud?.isReady ?? false)) {
      unawaited(syncNow(trigger: 'note-close'));
    }
  }

  /// Full-text search, wherever the index happens to live.
  ///
  /// On the worker path it is a message round-trip; on the in-process path (an
  /// explicit [inspector], i.e. tests) it queries the local [searchIndex]. Async
  /// either way so callers do not have to know which.
  /// The one word search: the Search screen and the Library ask here. It finds
  /// what the last scan read and the pages written since. [someWords] adds the
  /// pages with a part of the words: for Search, not for a list that filters.
  Future<List<PkmsSearchResult>> searchNotes(
    String query, {
    String? tag,
    String? status,
    int limit = 50,
    bool someWords = false,
  }) async {
    List<PkmsSearchResult> found;
    try {
      found = await _searchIndexed(query, tag, status, limit, someWords);
    } on VaultWorkerStopped {
      // One more try: a new worker takes the place of the one that stopped.
      found = await _searchIndexed(query, tag, status, limit, someWords);
    }
    final recent = recentWrites.search(query, tag: tag, status: status);
    final recentPaths = {for (final hit in recent) hit.path};
    final merged = withRecentResults(
      found.where((hit) {
        if (recentWrites.isDeleted(hit.path)) return false;
        // The page's new text is searched below; its tasks and a list of all
        // pages are not.
        return hit.kind == 'task' ||
            query.trim().isEmpty ||
            recentWrites.sourceFor(hit.path) == null ||
            // The search below asks for every word.
            hit.matchedIn == SearchMatch.someWords &&
                !recentPaths.contains(hit.path);
      }),
      recent,
      query,
    );
    return merged.take(limit).toList();
  }

  Future<List<PkmsSearchResult>> _searchIndexed(
    String query,
    String? tag,
    String? status,
    int limit,
    bool someWords,
  ) async {
    final worker = await _livingWorker();
    if (worker == null) {
      return searchIndex.search(
        query,
        tag: tag,
        status: status,
        limit: limit,
        someWords: someWords,
      );
    }
    final results = await worker.search(
      query,
      tag: tag,
      status: status,
      limit: limit,
      someWords: someWords,
    );
    if (!searchReady) {
      // The worker now loads its search index on the first query. No revision
      // bump: that made the Search screen re-run and drop this first answer.
      startupMark('search-ready', {'trigger': 'first-query'});
      searchReady = true;
    }
    return results;
  }

  /// Re-reads `_system/clusters/snapshot.json` (schema 1) into memory; call
  /// after anything rewrites it, then [refreshDerived].
  Future<void> reloadClusterSnapshot() => _reloadClusterSnapshot();

  /// Sets or removes a user-chosen display name for [label]. A trimmed empty
  /// name removes the entry; otherwise it sets it. Persists the whole map back
  /// to `_system/clusters/names.json` and notifies listeners.
  Future<void> renameCluster(String label, String name) async {
    final opened = vault;
    if (opened == null) return;
    final trimmed = name.trim();
    const path = clusterNamesPath;
    final next = await inWriteTurn(opened.storage, path, () async {
      // From the file: a sync may have brought names since. A damaged one throws.
      final all = await readSettingsMap(opened.storage, path, schema: 1);
      final saved = all?['names'];
      final next = <String, String>{
        if (saved is Map)
          for (final e in saved.entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
      };
      if (trimmed.isEmpty) {
        next.remove(label);
      } else {
        next[label] = trimmed;
      }
      await opened.storage.createDirectory('_system/clusters');
      await opened.storage.writeText(
        path,
        '${JsonEncoder.withIndent('  ').convert({...?all, 'schema': 1, 'names': next})}\n',
      );
      return next;
    });
    _clusterNames = next;
    notifyListeners();
  }

  final List<Future<void>> _workerShutdowns = [];

  Future<void> shutdown() async {
    livePeers = null;
    _cancelTimers();
    _feedTimer?.cancel();
    // Flush the debounce before invalidating ownership or closing SQLite.
    final pendingSave = dirty ? save(syncAfter: false) : Future.value(false);
    _disposed = true;
    _stopVaultWatch();
    cancelRebuild = true;
    _shutdownWorker();
    await Future.wait<void>([
      pendingSave.then((_) {}),
      ..._vaultOpens,
      ..._workerShutdowns,
      ?_activeScan,
      for (final writes in _noteWritesOf.values) ...writes.values,
      for (final mutation in _noteMutations.values) mutation.then((_) {}),
      ?_mutationRefreshFuture,
      for (final sync in _syncFlights) sync.then((_) {}),
    ]);
    await vault?.maintenance.flushIndex();
    await vault?.maintenance.flushSearch();
  }

  @override
  void dispose() {
    flushEditor = null;
    livePeers = null;
    _disposed = true;
    _feedTimer?.cancel();
    _calendarLinkTimer?.cancel();
    _stopVaultWatch();
    _pageRequests?.close();
    if (_foregroundGeneration != null) {
      _foregroundGeneration = null;
      unawaited(_stopSyncForeground());
    }
    dirtyNotifier.dispose();
    syncProgressTick.dispose();
    _cancelTimers();
    for (final limit in _saveLimits) {
      limit.cancel();
    }
    _saveLimits.clear();
    // The search file is a cache; a vault that vanished mid-close just loses it.
    _workerShutdowns.add(flushSearch().catchError((_) {}));
    _shutdownWorker();
    super.dispose();
  }
}

bool _notComposing() => false;

/// Whether the Today note shown on [openedAt] should be refreshed because
/// [now] falls on a different calendar day (day rollover while backgrounded).
bool shouldRolloverToday({required DateTime openedAt, required DateTime now}) {
  return openedAt.year != now.year ||
      openedAt.month != now.month ||
      openedAt.day != now.day;
}

/// [peer]: the other side is a paired device, not a server. [webDav]: it is a
/// server of any kind, so it is not called Nextcloud.
String friendlySyncError(
  Object error, {
  bool peer = false,
  bool webDav = false,
}) {
  final other = peer
      ? 'The other device'
      : webDav
      ? 'The server'
      : 'Nextcloud';
  if (error is WebDavStatusException &&
      (const {502, 503, 504}.contains(error.statusCode) ||
          error.statusCode >= 520 && error.statusCode <= 530)) {
    return '${peer || webDav ? other : 'Nextcloud server'} is unreachable '
        '(${error.statusCode}). '
        'Your pages are saved on this device; sync will retry.';
  }
  if (error is SocketException || error is TimeoutException) {
    return '${peer
            ? 'The connection to the other device'
            : webDav
            ? 'The connection to the server'
            : 'Nextcloud connection'} '
        'was interrupted. Progress was saved; Retry resumes.';
  }
  if (error is HandshakeException) {
    return peer
        ? 'The other device could not be verified.'
        : webDav
        ? "The server's security certificate could not be verified."
        : 'Nextcloud security certificate could not be verified.';
  }
  if (error is FileSystemException) {
    return 'Anthorum could not update the local box: '
        '${error.osError?.message ?? error.message}';
  }
  if (error is FormatException) return 'Sync data could not be read.';
  final text = switch (error) {
    HttpException(message: final said) => said,
    StateError(message: final said) => said,
    _ => '$error',
  };
  // Only a status code: a path or an id can hold the same digits.
  final code = error is WebDavStatusException
      ? error.statusCode
      : int.tryParse(RegExp(r'(?:^|\s)(\d{3})$').firstMatch(text)?[1] ?? '');
  if (code == 401 || code == 403) {
    return peer
        ? 'The other device no longer lets this one in. Remove each device on '
              'the other one, then share again.'
        : webDav
        ? 'The server rejected the login. Check the user name and password.'
        : 'Nextcloud rejected the login. Re-enter the app password.';
  }
  if (code == 404) {
    return peer
        ? 'The box was not found on the other device.'
        : webDav
        ? 'The folder in the WebDAV address was not found.'
        : 'The configured Nextcloud folder was not found.';
  }
  if (text.contains('PROPFIND invalid file metadata')) {
    return '$other returned invalid file '
        'metadata.';
  }
  if (text.startsWith('Local file changed before upload')) {
    return 'A file changed while it was being sent. The next sync sends it.';
  }
  if (error is HttpException &&
      RegExp(r'(checksum|size) mismatch|truncated body').hasMatch(text)) {
    return 'A file did not arrive whole and was not used. '
        'The next sync tries again.';
  }
  if (code == 507) {
    return '$other is out of storage space.';
  }
  return failedLine('Sync stopped before completion', error);
}

/// Top-level entry for `compute()` — runs community detection off the UI
/// thread. Mirrors `runForceLayout` in packages/anthorum_ui/lib/graph.dart. `computeCommunities` is
/// deterministic and touches nothing but its argument, so it is isolate-safe.
CommunityMap computeCommunitiesIsolate(VaultIndex index) =>
    computeCommunities(index);

CommunityMap communitiesFromSnapshotIsolate(
  (VaultIndex, Map<String, List<String>>) input,
) => communitiesFromSnapshot(input.$1, input.$2);

/// True while a sync waits for the server's first answer.
bool syncStageWaitsForServer(String? stage) =>
    stage == 'probe-root' ||
    stage == 'prepare-remote-folder' ||
    stage == 'push-first';

/// Readable text for a sync engine stage id (`push-local`,
/// `sync-file 3/9 · notes/a.typ`); unknown ids pass through.
String syncStageLabel(String stage) {
  final cut = stage.indexOf(' · ');
  final id = cut < 0 ? stage : stage.substring(0, cut);
  final detail = cut < 0 ? '' : stage.substring(cut);
  if (id.startsWith('sync-file ')) return 'Syncing ${id.substring(10)}$detail';
  if (id.startsWith('verify-remote-writes ')) {
    return 'Verifying uploads ${id.substring(21)}$detail';
  }
  if (id.startsWith('sync-failed-files ')) {
    return '${id.substring(18)} files to retry next sync$detail';
  }
  final label = const {
    'load-local-state': 'Checking local pages',
    'scan-local-shortcut': 'Checking local pages',
    'scan-local': 'Checking local pages',
    'probe-root': 'Checking server',
    'prepare-remote-folder': 'Connecting to server',
    'list-remote': 'Reading server list',
    'push-first': 'Uploading changes',
    'push-local': 'Uploading changes',
    'detect-renames': 'Matching renamed pages',
    'download-archive': 'Downloading box',
    'validate-archive': 'Checking download',
    'extract-archive': 'Unpacking download',
    'save-local-state': 'Finishing sync',
    'prune-revisions': 'Finishing sync',
    'index-local-changes': 'Updating index',
  }[id];
  return label == null ? stage : '$label$detail';
}
