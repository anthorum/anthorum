import 'widgets/github_project_board.dart';
import 'battery_mode.dart';
import 'widgets/primary_nav.dart';
import 'widgets/ds/page_header.dart';
import 'reading_log.dart';
import 'review_queue.dart';
import 'screenshot_events.dart';
import 'screenshot_import.dart';
import 'review/review_store.dart';
import 'widgets/review_sheet.dart';
import 'widgets/new_document_sheet.dart';
import 'widgets/document_sheet.dart';
import 'widgets/group_sheet.dart';
import 'group_spaces.dart';
import 'widgets/heal_cards.dart';
import 'widgets/fact_decision_tile.dart';
import 'widgets/flashcards_screen.dart';
import 'widgets/topic_change_tile.dart';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show AppPaths, adoptLegacyVaultState, writeSampleVault;
import 'package:anthorum_core/anthorum_core.dart'
    show
        appSatisfies,
        countYear,
        recapYear,
        RegistryEntry,
        EnrichArticleTag,
        HealRecord,
        enrichArticleTags,
        partOfTargets,
        partOfValue,
        partOfWritesLinks,
        picturePaths,
        picturesField;

import 'namespace_migration.dart';

import 'dart:async';

import 'widgets/app_icons.dart';
import 'widgets/ds/app_popover.dart';
import 'calendar_feeds.dart';

import 'dart:ui' show AppExitResponse;
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, compute, defaultTargetPlatform, listEquals, setEquals;
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'diagnostics/app_log.dart';
import 'diagnostics/redact.dart';

import 'package:typst_flutter/typst_flutter.dart';
import 'package:anthorum_audio/anthorum_audio.dart'
    show audioDurationMs, peaksFromWav;
import 'package:anthorum_core/enrich.dart';
import 'package:anthorum_core/table.dart'
    show
        ColumnType,
        TableColumn,
        ViewLayout,
        columnsForKind,
        linkAdded,
        loadTypstTable,
        patchTypstCellText,
        tableReadOnlyPath,
        typstCellText,
        typstCellWrapper;

import 'table/typed_property.dart';

import 'package:anthorum_core/anthorum_core.dart'
    show
        Decision,
        NoteOrigin,
        AddFieldStatus,
        Ontology,
        addOntologyField,
        loadOntology,
        acceptLoan,
        equipmentUsage,
        runningWorkTask,
        loanHistoryFor,
        EnrichSkipped,
        decisionsDir,
        encodeDecisions,
        loadDecisions,
        LinkStatus,
        loadLinkStatuses,
        ClassReadiness,
        runClusterStep,
        Board,
        readBoard;
import 'package:anthorum_core/values.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        HealOutcome,
        applyEdits,
        allClaims,
        exportClaims,
        healPreview,
        healSha,
        pickTargetRecords;

import 'widgets/pick_link_target_sheet.dart';

import 'package:anthorum_core/safe_file_name.dart'
    show exportFileStem, safeNoteFileName;

import 'ai/ai_settings.dart';

import 'package:anthorum_core/anthorum_core.dart'
    show aiSettingsPieceFrom, buildAiSettingsPack;

import 'import_error.dart';
import 'settings_path.dart' show settingsPathFor;
import 'screenshots_auto_send.dart';
import 'widgets/ai_setup_share_sheet.dart';
import 'article_jobs.dart';
import 'web_article.dart';
import 'web_clip_server.dart';
import 'bibliography.dart';
import 'thesis/paper_pages.dart';
import 'thesis/project_bibliography.dart';
import 'thesis/draft_notes.dart';
import 'thesis/project_build.dart';
import 'thesis/project_preview.dart';
import 'controlled_editor.dart';
import 'project_file_guard.dart';
import 'editor_autocomplete.dart'
    show MentionQueryCache, pagesForPart, partSuggestions, wikiLinkPart;
import 'entity_kinds.dart';
import 'enrich_ledger_retry.dart';
import 'metadata_lines.dart';
import 'graph.dart';
import 'atlas_views.dart';
import 'knowledge_screen.dart';
import 'scan/scan_camera.dart';
import 'surfaces.dart';
import 'scan/scan_screens.dart';
import 'news/news_desk_actions.dart';

import 'package:anthorum_core/anthorum_core.dart'
    show channelKind, newsDeskViews, newsItemKind;

import 'saved_searches.dart';
import 'favorites.dart';
import 'markdown_article_import.dart';
import 'screenshots_ocr.dart';
import 'screenshots_pull.dart';
import 'widgets/screenshot_strip.dart';
import 'lab_results.dart';
import 'bot_vault/decisions.dart';
import 'olt/olt_client.dart';
import 'olt/olt_cache.dart';
import 'connectors/olt_connector.dart';
import 'widgets/external_entity_page.dart';
import 'mobile_share_intake.dart';
import 'live/live_setting.dart';
import 'live/live_session.dart';
import 'live/live_text.dart';
import 'models.dart';
import 'month_calendar.dart';
import 'nextcloud_sync.dart';
import 'p2p/p2p_node.dart';
import 'p2p/p2p_service.dart';
import 'p2p/serial_runner.dart';
import 'widgets/settings/devices_page.dart';
import 'widgets/settings/extensions_page.dart';
import 'p2p/sync_attention.dart';
import 'p2p/sync_files.dart';
import 'p2p/sync_overview.dart';
import 'widgets/settings/sync_overview_page.dart';
import 'p2p/sync_history.dart';
import 'p2p/sync_record.dart';
import 'widgets/settings/sync_changes_page.dart';
import 'widgets/settings/sync_versions_page.dart';
import 'nextcloud_sync/conflict_choice.dart';
import 'nextcloud_sync/page_check.dart';
import 'nextcloud_sync/vault_hint.dart';

import 'package:anthorum_core/validation.dart';

import 'platform_file_actions.dart';
import 'processing_jobs.dart';
import 'widgets/processing_screen.dart';
import 'pdf/pdf_convert.dart';
import 'pdf/pdf_reader_screen.dart';
import 'pdf/paper_link.dart';
import 'report.dart';
import 'repo_map_service.dart';

import 'package:anthorum_core/anthorum_core.dart'
    show
        AgentFact,
        GitHubRepoRef,
        RepoFileMention,
        tasksNamingFiles,
        RepoPathIndex,
        parseGitHubRepo,
        repoNodePrefix,
        repoOfProperties,
        factsAwaitingDecision,
        readFactDecisions,
        readFactRecords,
        recordFactDecision,
        withMermaidDrawings;

import 'widgets/repo_map_view.dart';
import 'repo_map_follow.dart';
import 'github/github_client.dart' show GitHubClient;

import 'package:anthorum_core/anthorum_core.dart' show RepoMap;

import 'package:anthorum_core/book_import.dart'
    show BookPages, BookProblem, bookFileExtensions, bookPages, readBook;
import 'package:pdfrx/pdfrx.dart' show PdfDocument;
import 'package:anthorum_core/anthorum_core.dart'
    show
        HighlightedBook,
        addHighlights,
        bookPage,
        highlightsSeenPath,
        parseHighlights,
        readHighlightsSeen,
        writeHighlightsSeen;
import 'retrieval/graph_svg.dart';
import 'retrieval/hybrid_search.dart';
import 'retrieval/semantic_search_controller.dart';
import 'preview_tree.dart';
import 'rich_editor.dart';
import 'rich_editor/divider_spec.dart';
import 'rich_editor/block_palette.dart';
import 'image_crop.dart';
import 'scanner.dart';

import 'package:anthorum_core/search_index.dart';

import 'table/create_table.dart';
import 'table/entity_table_source.dart'
    show EntityTableSource, installedPackPaths;
import 'table/record_peek.dart' show PickRelation;
import 'table/relation_picker.dart' show relationPickerFor;
import 'table/list_shell.dart' show ListAction, ListActionsButton;
import 'table/table_entry.dart';
import 'table/to_table_sheet.dart';
import 'table/database_controller.dart';
import 'table/database_screen.dart';
import 'table/database_view_store.dart';
import 'task_scheduler.dart';
import 'database/anthorum_database.dart';
import 'database/paged_notes.dart';
import 'import/legacy_import_plan.dart';
import 'import/legacy_import_runner.dart';
import 'vault.dart';
import 'vault_lock.dart';
import 'sync_notices.dart';
import 'widgets/background_sync_notice.dart';
import 'vault_registry.dart';
import 'unused_pictures.dart';
import 'vault_storage.dart';
import 'widgets/start_page.dart';
import 'widgets/anthorum_password_dialog.dart';
import 'folder_secrets.dart';
import 'anthorum_home.dart';

import 'package:anthorum_core/anthorum_core.dart'
    show applyInferredExtensions, vaultIsFresh;

import 'sample_vault.dart';
import 'voronoi_view.dart';
import 'widgets/app_version.dart';
import 'widgets/constants.dart';
import 'widgets/add_to_note_sheet.dart';
import 'widgets/sync_conflict_dialog.dart';
import 'p2p/peer_entry.dart';
import 'widgets/date_format.dart';
import 'widgets/note_picker_sheet.dart';
import 'widgets/share_from_sheet.dart';
import 'widgets/entity_header.dart';
import 'widgets/family_tree_view.dart' show isFamilyBoard;
import 'widgets/loan_list.dart';
import 'widgets/board_filter.dart' show boardViewPref;
import 'widgets/unified_board.dart';
import 'github/send_issue.dart';
import 'widgets/kind_icon_picker.dart';
import 'widgets/enrich_review.dart';
import 'widgets/format_fix_dialog.dart';

import 'package:anthorum_core/page_format.dart';

import 'widgets/linked_references.dart';
import 'widgets/entity_timeline.dart';
import 'widgets/entity_relationships.dart';
import 'widgets/dialogs.dart';
import 'widgets/library_add_dialogs.dart';
import 'widgets/remove_asks.dart';
import 'widgets/editor_panel.dart';
import 'widgets/journal_feed.dart';
import 'widgets/links_panel.dart';
import 'widgets/loading.dart';
import 'widgets/reading_mode.dart';
import 'widgets/screenshot_view.dart';
import 'audio/audio_note_doc.dart';
import 'audio/audio_note_actions.dart';
import 'audio/processing_policy.dart';
import 'audio/transcript_jobs.dart';
import 'module_pack_io.dart';
import 'github/module_updates.dart';

import 'package:anthorum_core/anthorum_core.dart'
    show
        InstalledModule,
        ModuleProgress,
        listInstalledModules,
        moduleProgress,
        rescheduleModule;

import 'usage_counter.dart';
import 'widgets/year_recap_page.dart';
import 'widgets/audio_inline_card.dart';
import 'widgets/audio_note_screen.dart';
import 'widgets/audio_shelf.dart';
import 'widgets/audio_sheets.dart';
import 'widgets/settings_sheet.dart';
import 'widgets/ds/app_empty_state.dart';
import 'widgets/ds/app_search_field.dart';
import 'widgets/ds/app_sheet.dart';
import 'widgets/link_part_sheet.dart';
import 'widgets/slm_card.dart';
import 'widgets/ds/app_tile.dart';
import 'widgets/nextcloud_connect_dialog.dart';
import 'widgets/snack.dart';
import 'desktop_updater.dart' as updater;
import 'android_updater.dart' as apk_updater;
import 'widgets/update_available_dialog.dart';
import 'widgets/sync_dashboard.dart';
import 'widgets/sync_status.dart';
import 'widgets/idea_hub.dart';
import 'widgets/vaults_sheet.dart';
import 'widgets/share_sheets.dart';
import 'share_spaces.dart';
import 'open_requests.dart';
import 'p2p/live_share.dart' show LiveShareStatus, readLivePackage;

import 'package:anthorum_core/anthorum_core.dart'
    show
        Annotation,
        AnnotationKind,
        annotationFromSelection,
        newAnnotationId,
        DocumentTemplate,
        listDocumentTemplates,
        DocumentInboxLine,
        daysToDeadline,
        documentChapters,
        documentInboxLines,
        documentInboxTags,
        GroupSpace,
        GroupChange,
        GroupCopy,
        readGroupSpace,
        readGroupMe,
        pendingGroupChanges,
        groupCopies,
        buildGroupInvite,
        buildGroupBundle,
        resolveGroupCopy,
        peekGroupBundle,
        mountsSettingsPath,
        parseMounts,
        createDocumentFromTemplate,
        ReviewPackageContents,
        parseReviewPackage,
        buildReviewPackage,
        reviewerIdFromName,
        installReview,
        ensureShareOwnerId,
        AgeNoMatch,
        SharePackageContents,
        ShareRecord,
        ShareSelect,
        ShareSpaceRecord,
        listShareRecords,
        readShareFile,
        shareRecordPath,
        writeShareRecord;

import 'widgets/work_surface.dart';
import 'widgets/whiteboard.dart' show BoardsTabController;
import 'widgets/today_dock.dart';
import 'widgets/today_sheet.dart';
import 'widgets/task_clock.dart';
import 'widgets/task_fields.dart' show setOneTaskField, taskRemoveStatus;
import 'widgets/task_pictures.dart' show pickPictures;
import 'widgets/task_remove.dart';
import 'widgets/virtual_plain_editor.dart';
import 'workspace_controller.dart';
import 'widgets/banner.dart';
import 'atlas.dart';
import 'widgets/atlas_bar.dart';
import 'due_phrase.dart';

export 'widgets/app_version.dart';
export 'widgets/date_format.dart';
export 'widgets/sync_status.dart';
export 'widgets/work_surface.dart'
    show TodayPage, continueReadingEligible, isTaskInTodayAgenda, isTaskOverdue;

part 'app_mobile/update_flow.dart';
part 'app_mobile/enrich_flow.dart';
part 'app_mobile/incoming_flow.dart';
part 'app_mobile/article_links_flow.dart';
part 'app_mobile/audio_flow.dart';
part 'app_mobile/book_import_flow.dart';
part 'app_mobile/highlights_flow.dart';
part 'app_mobile/markdown_import_flow.dart';
part 'app_mobile/module_flow.dart';
part 'app_mobile/vault_import_flow.dart';
part 'app_mobile/vault_lifecycle.dart';
part 'app_mobile/sync_flow.dart';
part 'app_mobile/knowledge_flow.dart';
part 'app_mobile/settings_flow.dart';
part 'app_mobile/magic_flow.dart';
part 'app_mobile/share_flow.dart';
part 'app_mobile/navigation_flow.dart';
part 'app_mobile/reading_flow.dart';
part 'app_mobile/graph_flow.dart';
part 'app_mobile/home_panes.dart';
part 'app_mobile/library_add_flow.dart';
part 'app_mobile/repo_map_flow.dart';
part 'app_mobile/p2p_flow.dart';
part 'app_mobile/shares_flow.dart';
part 'app_mobile/group_flow.dart';
part 'app_mobile/review_flow.dart';
part 'app_mobile/due_offer_flow.dart';
part 'app_mobile/web_save_flow.dart';

String? _equipmentLoanSummary(VaultIndex index, String equipmentId) {
  final usage = equipmentUsage(index)[equipmentId];
  if (usage == null || usage.loans == 0) return null;
  final returned = usage.lastReturned;
  final date = returned == null
      ? ''
      : ' · last returned ${returned.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][returned.month - 1]}';
  return '${usage.loans} loans · ${usage.hoursOut.round()} h out$date';
}

const _autoRelatedMarker = '// tylog:auto-related';

/// Removes the generated `// tylog:auto-related` block so a relink pass can
/// write a fresh one without duplicating.
///
/// Consumes only the block itself — its `== Related` heading and the
/// `#tylog.ref-note(...)` items — and keeps anything that follows. article-pipeline
/// writes the block last, so today nothing follows it in any of the 159 notes
/// that carry one; truncating to EOF was correct only for as long as that
/// holds. The moment a user types below their Related section, a relink would
/// delete what they wrote, with no error and nothing to undo.
/// Asset paths a note's source needs to compile, as written: its images
/// (`"assets/…png"`) and the data files it [referencedDataPaths] reads.
Set<String> referencedAssetPaths(String source) => {
  ...RegExp(
    r'"(/?assets/[^"]+\.(?:png|jpe?g|gif|svg|webp|bmp))"',
    caseSensitive: false,
  ).allMatches(source).map((m) => m.group(1)!),
  ...referencedDataPaths(source),
};

/// Files a note's own Typst code reads, such as a chart's
/// `csv("/assets/data/x.csv")`.
Set<String> referencedDataPaths(String source) => RegExp(
  r'\b(?:csv|json|toml|yaml|xml|read)\(\s*"(/?assets/[^"]+)"',
).allMatches(source).map((m) => m.group(1)!).toSet();

/// Stable key of [referencedAssetPaths]: equal keys mean no asset to reload.
String referencedAssetKey(String source) =>
    (referencedAssetPaths(source).toList()..sort()).join('\n');

String stripAutoRelated(String source) {
  final marker = RegExp(
    '(?:^|\\n)${RegExp.escape(_autoRelatedMarker)}(?:\\r?\\n|\$)',
  ).firstMatch(source);
  if (marker == null) return source;
  final before = source
      .substring(0, marker.start)
      .replaceFirst(RegExp(r'[\r\n]+$'), '');
  final lines = source.substring(marker.end).split('\n');
  final relatedHeading = RegExp(r'^\s*=+\s');
  final refItem = RegExp(r'^\s*(?:[-+*]\s*)?#(?:tylog|anthorum)\.ref-note\(');
  var i = 0;
  if (i < lines.length && relatedHeading.hasMatch(lines[i])) i++;
  while (i < lines.length &&
      (lines[i].trim().isEmpty || refItem.hasMatch(lines[i]))) {
    i++;
  }
  final tail = lines
      .sublist(i)
      .join('\n')
      .replaceFirst(RegExp(r'^[\r\n]+'), '')
      .trimRight();
  return tail.isEmpty ? before : '$before\n\n$tail';
}

/// Typst for the screen: a formula wider than the page is made smaller, where
/// it would run off both sides of a phone. On one line, without a line break.
const shrinkWideFormulas =
    '#show math.equation.where(block: true): it => layout(size => { '
    'let wide = measure(it).width; '
    'if wide <= size.width { it } '
    'else { scale(size.width / wide * 100%, reflow: true, it) } })';

/// [source] with a `#bibliography` of [paths] appended when it cites
/// anything, so `@key` and `#cite(<key>)` resolve in a preview.
String withBibliography(String source, List<String> paths) {
  if (paths.isEmpty ||
      !RegExp(r'(^|[\s\[(])@[A-Za-z0-9_.:-]+|#cite\(').hasMatch(source)) {
    return source;
  }
  final files = paths.map((path) => '"$path"');
  final directive = paths.length == 1
      ? '#bibliography(${files.single})'
      : '#bibliography((${files.join(', ')}))';
  return '$source\n$directive\n';
}

String? refNoteHeading(String source) => _refNoteField(source, 'heading');

/// The passage id a `label:` link points at.
String? refNoteLabel(String source) => _refNoteField(source, 'label');

String? _refNoteField(String source, String name) => RegExp(
  '(?:^|[(,\\s])$name'
  r'\s*:\s*"((?:\\.|[^"\\])*)"',
).firstMatch(source)?.group(1)?.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');

/// The articles a "Relink vault" pass may rewrite.
///
/// An `llm_provider` property means article-pipeline generated that note's
/// auto-related block from a language model. Those suggestions beat
/// [suggestLinkTargets], which only matches tags/citations/titles exactly, and
/// both write the same `// tylog:auto-related` block — so relinking such a
/// note would silently replace better links with worse ones. Leave them alone.
List<NoteRef> relinkCandidates(Iterable<NoteRef> notes) => [
  for (final note in notes)
    if (note.kind == 'article' && !_hasLlmLinks(note)) note,
];

bool _hasLlmLinks(NoteRef note) {
  final provider = note.properties['llm_provider'];
  return provider is String && provider.isNotEmpty;
}

String? vaultEntryLocation(VaultEntry? entry) =>
    entry?.treeUri ??
    (entry == null || entry.path.isEmpty ? entry?.name : entry.path);

ThemeMode themeModeFromName(String name) => switch (name) {
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  _ => ThemeMode.system,
};

String themeModeName(ThemeMode mode) => switch (mode) {
  ThemeMode.light => 'light',
  ThemeMode.dark => 'dark',
  ThemeMode.system => 'system',
};

class AnthorumApp extends StatefulWidget {
  const AnthorumApp({super.key});

  @override
  State<AnthorumApp> createState() => _AnthorumAppState();
}

class _AnthorumAppState extends State<AnthorumApp> {
  // App-wide light/dark/system selection. Held in the tree (not a global) so it
  // is disposed with the app and cannot leak state between widget tests. The
  // persisted value in [VaultRegistry.themeMode] flows up from HomeScreen once
  // the registry has loaded, via [_setThemeMode].
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    PopoverAnchor.install();
  }

  void _setThemeMode(ThemeMode mode) {
    if (mode == _themeMode) return;
    setState(() => _themeMode = mode);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Anthorum',
      theme: anthorumTheme(Brightness.light),
      darkTheme: anthorumTheme(Brightness.dark),
      themeMode: _themeMode,
      builder: (context, child) =>
          NotificationListener<ScrollUpdateNotification>(
            onNotification: UsageCounter.instance.scrolled,
            child: child!,
          ),
      home: HomeScreen(
        themeMode: _themeMode,
        onThemeModeChanged: _setThemeMode,
      ),
    );
  }
}

/// Phones stop the foreground poll in the background (battery; the
/// background worker takes over); desktops keep it.
bool stopsPollingInBackground(TargetPlatform platform) =>
    platform == TargetPlatform.android || platform == TargetPlatform.iOS;

/// The Journal's scroll: opens where it was left when a page over it closes.
class _JournalScroll extends ScrollController {
  _JournalScroll() {
    addListener(() {
      if (positions.length == 1) kept = offset;
    });
  }

  double kept = 0;

  @override
  double get initialScrollOffset => kept;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged,
    this.onCompilePdf,
    this.onSharePdf,
    this.databaseOpener,
    this.databaseCloser,
    this.startup,
  });

  /// Current app-wide appearance and the callback to change it, both owned by
  /// [AnthorumApp]. Optional so tests can mount HomeScreen without wiring theming.
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;
  final Future<Uint8List> Function({
    required String source,
    required Map<String, Uint8List> files,
    String paper,
  })?
  onCompilePdf;
  final Future<void> Function(String name, Uint8List pdf)? onSharePdf;
  final Future<AnthorumDatabase> Function()? databaseOpener;
  final Future<void> Function(AnthorumDatabase database)? databaseCloser;
  final Future<void> Function()? startup;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late final Future<AnthorumDatabase?> database;
  final Map<String, Future<AnthorumDatabase?>> _vaultDatabases = {};
  List<String> _favoriteIds = const [];
  bool _favoriteSaving = false;

  /// Recordings whose chip is already in the note but whose file/note are
  /// still being written (startup index and sync can delay SAF writes for
  /// minutes): playback and the waveform read from memory meanwhile.
  final Map<String, ({Uint8List bytes, List<int> peaks})> _pendingAudio = {};
  final Map<String, Future<void>> _audioNoteTasks = {};

  /// Attachments picked but still being copied into the vault: [_readAsset]
  /// serves them from the picked file, and opening waits on the copy.
  final Map<String, File> _pendingAttach = {};
  final Map<String, Future<void>> _attachTasks = {};
  final List<AnthorumDatabase> _additionalDatabases = [];
  bool _exiting = false;

  /// An automatic Android update check (or its dialog) is running.
  bool _autoUpdateRunning = false;

  /// This is the Android release build, which the GitHub APK updates.
  bool _androidSelfUpdatable = false;
  Future<void>? _shutdownFuture;
  Future<void>? _databaseCloseFuture;
  final _mentionQueryCache = MentionQueryCache();
  final _actionableSidecars = ActionableSidecarSummary();
  final _screenshotEventsSeen = <(Vault, String)>{};
  bool _addingScreenshotEvents = false;
  final Set<String> _reservedTaskIds = {};

  // CSV chip row counts by vault path: counted once, again when its table closes.
  final Map<String, int?> _csvRowCounts = {};

  String? _attachmentLabel(String assetPath) {
    final path = assetPath.startsWith('/') ? assetPath.substring(1) : assetPath;
    if (!path.toLowerCase().endsWith('.csv')) return null;
    if (!_csvRowCounts.containsKey(path)) _refreshCsvRowCount(path);
    return csvChipLabel(path.split('/').last, _csvRowCounts[path]);
  }

  void _refreshCsvRowCount(String path) {
    final opened = vault;
    if (opened == null) return;
    _csvRowCounts.putIfAbsent(path, () => null);
    unawaited(
      csvRowCount(opened.storage, path).then((count) {
        if (!mounted || !identical(vault, opened)) return;
        if (_csvRowCounts[path] == count) return;
        setState(() => _csvRowCounts[path] = count);
      }),
    );
  }

  final Set<String> _botDecidedItems = {};
  final sourceController = TextEditingController();
  final sourceEditorKey = GlobalKey<EditorState>();
  var _plainEditorKey = GlobalKey<VirtualPlainEditorState>();
  final _plainHistoryRevision = ValueNotifier<int>(0);
  late final AnthorumEditingController richController;
  late final WorkspaceController workspace;
  P2pService? _p2p;
  bool _inFront = true;

  /// P2P services of the closed vaults that have paired devices, by vault id.
  final _p2pClosed = <String, P2pService>{};
  Timer? _p2pClosedTimer;

  /// The last sync failure of each closed vault, by vault id then node id.
  final _p2pClosedErrors = <String, Map<String, String>>{};
  final _p2pSteps = SerialRunner();
  Timer? _p2pTimer;
  Timer? _p2pRescanTimer;
  // Launch lands in the journal editor with today's file open.
  String mode = 'normal';

  /// True until start-up has opened the vault (or given up). Until then an
  /// empty editor shows "Opening your notes...", not "No notes are open", and a capture tap
  /// waits instead of doing nothing (persona explorer 2026-12-16, N-011).
  bool _vaultOpening = true;

  /// The notes are not known yet: "No notes yet" would be wrong.
  bool get _awaitingNotes =>
      workspace.awaitingIndex || (vault == null && _vaultOpening);
  final Completer<void> _vaultOpened = Completer<void>();
  bool _editScreenshot = false;

  /// Pictures of deleted screenshots, waiting for [_dropPicture].
  final _picturesToDrop = <String>{};
  Vault? _picturesVault;
  bool _droppingPictures = false;

  /// Review annotations of the note open in reading mode (RT.2).
  List<Annotation> _readAnnotations = const [];
  DocumentReview _readReview = DocumentReview.empty;
  String? _readAnnotationsPath;

  /// Paths of the repositories mapped in [vault], for the files a note names
  /// (Repo map); loaded once per vault and after a map update.
  RepoPathIndex? _repoPaths;
  final _repoMapFollower = RepoMapFollower(
    desktop: Platform.isMacOS || Platform.isWindows || Platform.isLinux,
  );
  Timer? _repoMapTimer;
  Object? _repoPathsVault;

  Future<void> _loadRepoPaths(Vault v) async {
    final index = await loadRepoPathIndex(v.storage);
    if (!mounted || !identical(_repoPathsVault, v)) return;
    setState(() => _repoPaths = index);
  }

  String? _searchRevealQuery;
  int? _searchRevealOffset;
  String? _partsSource;
  List<PagePart> _parts = const [];
  (Object?, String)? _citedInKey;
  List<String> _citedIn = const [];

  /// Notes citing [key], derived once per index.
  List<String> _citingNotes(String key) {
    final index = this.index;
    if (_citedInKey?.$1 != index || _citedInKey?.$2 != key) {
      _citedInKey = (index, key);
      _citedIn = [
        for (final note in index?.notes ?? const <NoteRef>[])
          if (note.citations.contains(key)) note.path,
      ];
    }
    return _citedIn;
  }

  /// The open page's sections and passages, re-parsed only when it changes.
  List<PagePart> _pagePartsOf(String source) {
    if (source != _partsSource) {
      _partsSource = source;
      _parts = pageParts(source);
    }
    return _parts;
  }

  int _searchRevealGeneration = 0;

  /// Test seam for the asynchronous export path; the production entry point is
  /// the Share as PDF item in the page's ⋮ menu.
  @visibleForTesting
  Future<void> sharePdfForTesting() => _sharePdf();
  // Map, lens and filters of the graph pane (see graph_flow.dart).
  AtlasState _atlas = const AtlasState();
  List<AtlasView>? _atlasViews;

  /// Documents and mounted space names of the open vault, for the graph's
  /// Scope filter (PG.1); loaded with the saved views.
  List<({String label, String root})> _atlasDocuments = const [];
  Map<String, String> _atlasSpaceNames = const {};
  Vault? _atlasViewsVault;
  (Object, VaultIndex)? _atlasIndexMemo;
  (int, ({Map<String, int> kinds, Map<NoteOrigin, int> origins}))?
  _atlasCountsMemo;
  String? _graphSelectedPath;
  // Concept/note path the local graph is rooted at when expanded from the map.
  String? _graphFocusPath;

  final _graphCache =
      <
        ({
          int revision,
          int pendingRevision,
          String mode,
          int filter,
          String? focus,
          String? current,
        }),
        _AtlasGraph
      >{};
  int _graphCacheRevision = -1;

  /// The cached review-status enrich decision behind a proposed graph edge.
  EnrichDecision? _pendingEnrichDecision(String from, String to) {
    final view = _enrichDecisions;
    if (view == null || view.$1 != from) return null;
    for (final decision in view.$2.decisions) {
      if (decision.status == EnrichStatus.review &&
          decision.target?.path == to) {
        return decision;
      }
    }
    return null;
  }

  int primaryDestination = 0;
  int _libraryTab = 0;

  /// The Library on screen: the add button around it asks it what to add.
  LibraryView? _libraryShown;
  final _libraryAddTarget = LibraryAddTarget();
  final _backViews =
      <
        ({
          String mode,
          int destination,
          int libraryTab,
          KnowledgeView? knowledge,
          String? searchQuery,
          // Shown again over the view: the page was opened out of it.
          Board? board,
          // The page the board or the next page was opened over.
          String? note,
        })
      >[];

  Future<void> _clockMutation = Future<void>.value();

  /// Tasks whose Stop is queued: the pill hides at once, not after the scan.
  final Set<String> _stoppedKeys = {};
  TaskRef? get _runningTask => runningWorkTask(
    (index?.tasks ?? const <TaskRef>[]).where(
      (t) => !_stoppedKeys.contains('${t.notePath}#${t.id}'),
    ),
  );

  /// The day the arrows have stepped to but not opened yet. The header reads
  /// this first so a tap moves the date immediately.
  DateTime? _navDay;
  Timer? _navDebounce;
  Timer? _dueOfferTimer;
  final _dueOffered = <String>{};
  int _openGeneration = 0;

  double _swipeDx = 0;

  @visibleForTesting
  Future<void> connectStartForTesting(StartWay way) => _connectStart(way);

  @visibleForTesting
  Future<void> openReferenceForTesting(String source) =>
      _handleAtomSource(source, allowEdit: false);

  @visibleForTesting
  Future<NoteRef?> createEntityForTesting() => _createEntity();

  @visibleForTesting
  void resetGraphForTesting() {
    _atlas = const AtlasState();
    _graphFocusPath = null;
  }

  @visibleForTesting
  Future<void> openEntityKindTableForTesting(String kind, {String? partOfId}) =>
      _openEntityKindTable(kind, partOfId: partOfId);

  @visibleForTesting
  Future<void> saveLinksAsArticlesForTesting() => _saveLinksAsArticles();

  @visibleForTesting
  Future<int> relinkArticlesForTesting() => _relinkArticles(vault!);

  @visibleForTesting
  Future<void> refreshNoteAssetsForTesting(
    String source, {
    bool force = false,
  }) => _refreshNoteAssets(source, force: force);

  @visibleForTesting
  Future<void> refreshArticleJobsForTesting() => _refreshArticleJobs();

  void _rememberView({
    KnowledgeView? knowledge,
    String? searchQuery,
    bool today = false,
    String? page,
  }) {
    _backViews.add((
      mode: today ? 'today' : mode,
      destination: primaryDestination,
      libraryTab: _libraryTab,
      knowledge: knowledge,
      searchQuery: searchQuery,
      board: null,
      note: page,
    ));
  }

  /// Closes the open Search and keeps it for Back; null while it is closed.
  /// Search lies over the shell, so a view or page opened from More would
  /// otherwise change out of sight, under it.
  VoidCallback? _closeSearch;

  bool _leaveSearch() {
    final close = _closeSearch;
    if (close == null) return false;
    _closeSearch = null;
    close();
    return true;
  }

  void _enterView(String next) {
    final destination = primaryDestination;
    final left = _leaveSearch();
    if (left && destination != kSearchPlace) primaryDestination = destination;
    if (mode == next && !left) return;
    if (!left) _rememberView();
    setState(() => mode = next);
  }

  void _back() {
    // Back while typing keeps the text: save now, not after the autosave
    // debounce (persona roles 2026-12-16, "presses Back mid-typing").
    if (dirty) unawaited(_save(syncAfter: false));
    if (_backViews.isEmpty) {
      unawaited(_showToday());
      return;
    }
    ++_destinationGeneration;
    ++_openGeneration;
    if (mode == 'source' || mode == 'split') {
      richController.loadSource(sourceController.text);
    }
    if (mode == 'database') _closeDatabase();
    final previous = _backViews.removeLast();
    if (previous.mode == 'today') {
      unawaited(_showToday());
      if (previous.board case final board?) _openBoardScreen(context, board);
      return;
    }
    setState(() {
      mode = previous.mode;
      primaryDestination = previous.destination;
      _libraryTab = previous.libraryTab;
    });
    if (previous.knowledge case final view?) {
      unawaited(
        _showKnowledge(initialView: view, initialQuery: previous.searchQuery),
      );
    }
    if (previous.note case final path? when path != note) {
      unawaited(_openNote(path, rememberView: false));
    }
    if (previous.board case final board?) _openBoardScreen(context, board);
  }

  /// The open person as last saved, until the scan has read the page.
  (NoteRef, String, NoteRef)? _savedPersonMemo;

  String? selectedTag;
  VaultRegistry? vaultRegistry;
  final taskScheduler = TaskScheduler();
  Timer? _previewDebounceTimer;

  /// Phones: lighter checks on low battery or with the power saver on.
  final BatteryMode? _batteryMode =
      BatteryMode.supported && !Platform.environment.containsKey('FLUTTER_TEST')
      ? BatteryMode()
      : null;
  bool get _batterySaving => _batteryMode?.active ?? false;

  void _batteryModeChanged() {
    final saving = _batterySaving;
    if (workspace.syntaxOnlyScans == saving) return;
    workspace.syntaxOnlyScans = saving;
    if (!saving) {
      // Re-query the notes the battery-mode scans parsed from source only.
      unawaited(workspace.refreshIndex(always: true, updateStatus: false));
      _queueSemanticRefresh();
    }
  }

  Timer? _semanticRefreshTimer;
  Timer? _screenshotsApplyTimer;
  Timer? _screenshotsPullTimer;
  Timer? _enrichBundleTimer;
  bool _screenshotsPulling = false;
  bool _screenshotsPulledOnce = false;
  SemanticSearchController? _semantic;
  String? _debouncedPreviewSource;
  String? _pendingPreviewSource;
  String? _debouncedPreviewWidth;
  String? _pendingPreviewWidth;
  static const _previewPixelsPerPt = 2.0;
  // Path/date of the daily note last opened via _openToday(), so a resume
  // after midnight can detect the Today screen is showing a stale day.
  String? _todayNotePath;
  DateTime? _todayOpenedAt;
  // Last syncError/conflict count a snackbar fired for, so background sync
  // polling (which calls notifyListeners repeatedly while unchanged) doesn't
  // spam a snackbar per tick — only a genuinely new failure/conflict does.
  String? _lastSnackedSyncError;
  int _lastSnackedConflictCount = 0;
  bool _newPageInFlight = false;
  Map<String, List> _oltCache = const {};
  Set<String> _oltDecided = <String>{};
  DateTime? _oltLastSync;
  bool _oltCacheLoading = false;
  OltCacheMeta _oltMeta = const OltCacheMeta();
  bool _oltSignedOut = false;

  // Link badges of the open note, cached by (vault, note, index revision).
  Map<String, LinkStatus> _linkStatuses = const {};
  (Vault?, String?, int)? _linkStatusKey;

  void _loadLinkStatuses(Vault? v, String? path, VaultIndex? idx) {
    if (v == null || path == null || idx == null) return;
    final key = (v, path, workspace.indexRevision);
    if (_linkStatusKey == key) return;
    _linkStatusKey = key;
    unawaited(() async {
      Map<String, LinkStatus> loaded;
      try {
        loaded = await loadLinkStatuses(v.storage, idx, path);
      } catch (error) {
        debugPrint('Could not load link statuses: $error');
        return;
      }
      // A result for a note that is no longer open is dropped.
      if (!mounted || _linkStatusKey != key) return;
      setState(() => _linkStatuses = loaded);
    }());
  }

  Future<void> _undoLink(String link) async {
    final v = vault;
    final path = note;
    final idx = index;
    final device = vaultRegistry?.deviceId;
    if (v == null || path == null || idx == null || device == null) return;
    final lower = link.toLowerCase();
    final target = idx.notes
        .where((n) => n.id == link || n.title.toLowerCase() == lower)
        .firstOrNull;
    if (target == null) return;
    final saved = await workspace.mutateNote(
      path,
      (source) => unlinkRefNote(source, target.id),
    );
    if (!saved) return;
    await _appendEnrichLedger(v, enrichFeedbackDir, device, [
      EnrichFeedback(
        surface: link,
        entity: target.id,
        accepted: false,
        note: path,
        at: DateTime.now().toUtc().toIso8601String(),
        proposedBy: 'user',
      ),
    ]);
    _linkStatusKey = null;
    if (!mounted) return;
    setState(() {});
    showSnack(context, 'Link removed');
  }

  void _loadOltForToday() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (!openLabTwinOn.value || _oltCacheLoading) return;
    if (_oltLastSync != null &&
        DateTime.now().difference(_oltLastSync!) <
            const Duration(minutes: 15)) {
      return;
    }
    _oltLastSync = DateTime.now();
    _oltCacheLoading = true;
    unawaited(() async {
      try {
        final dir = await oltCacheDirectory();
        final cached = await loadOltCache(dir);
        final decided = await readDecidedOltIds(dir);
        final meta = await loadOltCacheMeta(dir);
        final signedOut = await oltClient.session == null;
        if (mounted && openLabTwinOn.value) {
          setState(() {
            _oltCache = cached;
            _oltDecided = decided;
            _oltMeta = meta;
            _oltSignedOut = signedOut;
            _setOltEntities(cached);
          });
        }
        final result = await refreshOltCache(oltClient, dir);
        if (mounted && openLabTwinOn.value) {
          setState(() {
            _oltCache = result.cache;
            _oltMeta = result.meta;
            _oltSignedOut = result.signedOut;
            _setOltEntities(result.cache);
          });
        }
      } catch (_) {
      } finally {
        _oltCacheLoading = false;
      }
    }());
  }

  /// Follows the OpenLabTwin switch of the open vault: off takes everything of
  /// it from the screen, on lets the next look at today load it (FZ.10).
  void _oltSwitched() {
    final on = workspace.enabledExtensions.value.contains('olt');
    if (on == openLabTwinOn.value) return;
    openLabTwinOn.value = on;
    _oltLastSync = null;
    _labResultsRevision = null;
    if (!on) {
      _oltCache = const {};
      _oltDecided = <String>{};
      _oltMeta = const OltCacheMeta();
      _oltSignedOut = false;
      workspace.setExternalEntities(const []);
    }
    _workspaceChanged();
    if (mounted) setState(() {});
  }

  void _setOltEntities(Map<String, List> cache) {
    final connector = OltConnector(() async => cache);
    unawaited(
      connector.refresh().then((_) {
        if (mounted && openLabTwinOn.value) {
          workspace.setExternalEntities(connector.entities());
        }
      }),
    );
  }

  void _markOltDecided(String id) {
    setState(() => _oltDecided = {..._oltDecided, id});
  }

  Vault? get vault => workspace.vault;

  Future<void> _bundleEnrichRecords() async {
    final v = workspace.vault;
    if (v == null) return;
    try {
      final moved = await bundleEnrichRecords(v.storage);
      if (moved > 0) debugPrint('enrich: bundled $moved records');
    } catch (error) {
      debugPrint('enrich: bundling failed: $error');
    }
  }

  VaultIndex? get index => workspace.entityIndex;
  set index(VaultIndex? value) => workspace.index = value;

  List<NoteRef>? _pagedLibraryNotes;
  int _pagedLibraryRevision = -1;
  @visibleForTesting
  int get pagedLibraryRevisionForTest => _pagedLibraryRevision;
  Vault? _pagedLibraryVault;
  bool _pagedLibraryLoading = false;
  String? get note => workspace.note;
  set note(String? value) => workspace.note = value;
  String get status => workspace.status;
  set status(String value) => workspace.status = value;
  bool get dirty =>
      workspace.dirty ||
      richController.isComposing ||
      (_plainEditorKey.currentState?.hasPendingChanges ?? false);
  String get helperSource => workspace.helperSource;
  Map<String, Uint8List> get typstPackageFiles => workspace.typstPackageFiles;
  String get bibliographySource => workspace.bibliographySource;
  set bibliographySource(String value) => workspace.bibliographySource = value;
  String get zoteroBibSource => workspace.zoteroBibSource;
  set zoteroBibSource(String value) => workspace.zoteroBibSource = value;
  NextcloudConfig? get cloud => workspace.cloud;
  set cloud(NextcloudConfig? value) => workspace.cloud = value;

  /// The open vault's Nextcloud hint, re-read at most every 10 s: the Sync
  /// page reloads twice a second and a SAF read is slow.
  ({String vaultId, DateTime at, NextcloudHint? hint})? _cloudHintCache;
  PkmsSearchIndex get searchIndex => workspace.searchIndex;
  PkmsValidationReport? get validation => workspace.validation;
  SyncResult? get lastSync => workspace.lastSync;
  List<SyncConflict> get syncConflicts => workspace.syncConflicts;
  DateTime? get lastSyncAt => workspace.lastSyncAt;
  String? get syncError => workspace.syncError;
  set syncError(String? value) => workspace.syncError = value;
  bool get syncing => workspace.syncing;
  String? get syncStage => workspace.syncStage;
  bool? get storageHealthy => workspace.storageHealthy;
  bool get rebuilding => workspace.rebuilding;
  double? get rebuildProgress => workspace.rebuildProgress;

  final _statusPillBounds = GlobalKey();
  final _taskClockBounds = GlobalKey();
  final _captureFocus = FocusNode();
  final _todayStorage = PageStorageBucket();
  final _journalScroll = _JournalScroll();
  String? _timestampCapturePath;
  (Vault?, String?)? _editorNote;
  bool _plainLongEditor = false;
  bool get _usePlainLongEditor =>
      note != _timestampCapturePath && _plainLongEditor;
  static const _shareChannel = MethodChannel('org.anthorum.app/share');
  bool _handlingShare = false;
  bool _loggingArticles = false;
  (Vault?, String, int)? _articlesLoggedAt;
  List<ArticleJob> _articleJobs = const [];

  /// Save from the web: the browser button's server, and when each queued
  /// page was last tried.
  Future<WebClipServer?>? _webClipServer;
  final _pageTries = <String, DateTime>{};
  bool _savingPages = false;
  final _processingJobs = ProcessingJobs();
  int _articleJobsGeneration = 0;
  (Vault?, bool, int)? _jobsRevision;

  Future<void> _refreshArticleJobs() async {
    final generation = ++_articleJobsGeneration;
    final currentVault = vault;
    unawaited(_processingJobs.refresh(currentVault?.storage));
    if (currentVault == null) {
      _articleJobs = const [];
      return;
    }
    try {
      final jobs = await loadArticleJobs(currentVault.storage);
      if (mounted &&
          identical(vault, currentVault) &&
          generation == _articleJobsGeneration) {
        final previousJobs = _articleJobs;
        setState(() => _articleJobs = jobs);
        unawaited(_relinkFinishedArticles(currentVault, previousJobs, jobs));
        unawaited(_saveQueuedPages(currentVault, jobs));
      }
    } catch (error) {
      if (mounted) showSnack(context, 'Could not read article jobs: $error');
    }
  }

  void _processingJobWritten(Vault currentVault, String path) {
    if (!mounted || !identical(vault, currentVault)) return;
    currentVault.restoreWriteMarkers(path, stale: false, pendingSync: true);
    workspace.queueCloudSync();
    unawaited(_refreshArticleJobs());
  }

  Future<void> _showProcessing() async {
    if (vault == null) return;
    unawaited(_processingJobs.refresh(vault!.storage));
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ProcessingScreen(
          jobs: _processingJobs,
          titleForPath: (path) => index?.notesByPath[path]?.title,
          onQueued: (path) {
            if (vault case final currentVault?) {
              _processingJobWritten(currentVault, path);
            }
          },
        ),
      ),
    );
  }

  void _showProcessingQueued() =>
      showProcessingQueued(context, () => unawaited(_showProcessing()));

  StreamSubscription<void>? _openRequests;

  /// Files the OS asked Anthorum to open (a double-clicked `.anthorumshare`).
  Future<void> _handleOpenRequests() async {
    if (vaultRegistry == null || vault == null || !mounted) return;
    for (final path in OpenRequests.instance.take()) {
      try {
        final bytes = await File(path).readAsBytes();
        if (!mounted) return;
        if (looksLikeShareFile(path, bytes)) {
          await _openSharedBytes(bytes);
        } else {
          showSnack(context, 'Anthorum opens .anthorumshare files only');
        }
      } on FileSystemException catch (error) {
        if (mounted) showSnack(context, 'Could not open: ${error.message}');
      }
    }
  }

  Future<void> _handlePendingShares() async {
    if (_handlingShare || vault == null || !mounted) return;
    _handlingShare = true;
    try {
      while (mounted && vault != null) {
        final data = await _shareChannel.invokeMapMethod<String, String>(
          'getPendingShare',
        );
        if (data == null || !mounted || vault == null) break;
        if (data['action'] == 'record') {
          // The take lands in today's log as a player card.
          _navDebounce?.cancel();
          _navDay = null;
          final inToday = await _openToday();
          if (inToday && mounted) {
            _backViews.clear();
            _showEditor();
            setState(() => primaryDestination = kJournalPlace);
          }
          await _recordAudioNote(inline: inToday);
          continue;
        }
        final path = data['path'];
        if (path != null &&
            mightBeShareFile(data['name'] ?? path, data['mime'])) {
          final bytes = await File(path).readAsBytes();
          if (looksLikeShareFile(data['name'] ?? path, bytes)) {
            await _openSharedBytes(bytes);
            continue;
          }
          if (!mounted || vault == null) break;
        }
        final mime = data['mime'] ?? '';
        final text = data['text'] ?? '';
        final article = SharedArticle.parse(text, title: data['title']);
        final targetVault = vault!;
        final audioNote = path != null && isSharedAudio(path, mime);
        final choice = await showAppSheet<String>(
          context,
          builder: (context) => AppSheet(
            title: 'Share',
            children: [
              ListTile(
                title: Text(
                  path != null
                      ? data['name'] ?? path.split('/').last
                      : article?.title ?? article?.url ?? text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (audioNote)
                ListTile(
                  leading: const Icon(Icons.audiotrack),
                  title: const Text('Save as audio note'),
                  subtitle: const Text('Default'),
                  onTap: () => Navigator.pop(context, 'audio'),
                ),
              if (path != null)
                ListTile(
                  leading: Icon(
                    mime.startsWith('image/')
                        ? Icons.image_outlined
                        : mime.startsWith('audio/') && !audioNote
                        ? Icons.audiotrack
                        : Icons.attach_file,
                  ),
                  title: const Text('Attach to today'),
                  subtitle: audioNote ? null : const Text('Default'),
                  onTap: () => Navigator.pop(context, 'attach'),
                ),
              if (path == null && article != null)
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('Save as article'),
                  subtitle: const Text('Fetch and convert the page to text'),
                  trailing: const Text('Default'),
                  onTap: () => Navigator.pop(context, 'article'),
                ),
              if (path == null)
                ListTile(
                  leading: const Icon(AppIcons.today),
                  title: Text(
                    article == null ? 'Add to today' : 'Add link to today',
                  ),
                  subtitle: article == null ? const Text('Default') : null,
                  onTap: () => Navigator.pop(context, 'today'),
                ),
            ],
          ),
        );
        if (!mounted || !identical(vault, targetVault)) continue;
        if (choice == 'article' && article != null) {
          await article.enqueue(targetVault.storage, device: _webSaver);
          _processingJobWritten(targetVault, article.path);
          if (mounted) _showPageQueued();
        } else if (choice == 'audio' && path != null) {
          await _saveSharedAudio(
            File(path),
            sourceApp: shareSourceApp(data['referrer']),
          );
        } else if (choice == 'attach' && path != null) {
          if (!await _captureTimestamp()) continue;
          if (!mounted || !identical(vault, targetVault)) continue;
          final asset = await _attachFile(File(path));
          if (asset != null && isSharedAudio(asset, mime)) {
            await _openAudioAsset(
              asset,
              open: false,
              shared: true,
              sourceApp: shareSourceApp(data['referrer']),
            );
          }
        } else if (choice == 'today') {
          if (!await _captureTimestamp()) continue;
          if (!mounted || !identical(vault, targetVault)) continue;
          richController.value = TextEditingValue(
            text: '${richController.text}$text',
            selection: TextSelection.collapsed(
              offset: richController.text.length + text.length,
            ),
          );
        }
      }
    } catch (error) {
      if (mounted) showSnack(context, 'Could not save share: $error');
    } finally {
      _handlingShare = false;
    }
  }

  /// Last (vault, note, index revision) enrichment ran for, the vault whose
  /// recent days got their blocks, and the open day's decisions.
  Object? _enrichRevision;
  (Vault, int, DateTime, EnrichMemory)? _enrichMemoryCache;
  (Object, _EnrichView)? _enrichMemo;
  (String, _EnrichView)? _enrichDecisions;

  /// The latest health report, loaded at most every 10 minutes per vault.
  List<HealthFinding> _healthFindings = const [];
  Object? _healthFindingsVault;
  DateTime? _healthFindingsAt;
  bool _enrichBusy = false;
  final _enrichShown = <(Vault, String, String, String)>{};
  EnrichSkipped _enrichSkipped = EnrichSkipped();
  Vault? _enrichSkippedVault;
  Future<void>? _enrichSkippedLoad;
  int _enrichSkippedGeneration = 0;
  Future<void> _enrichSkippedWrite = Future.value();
  Future<void> _enrichLedgerWrite = Future.value();
  final _enrichRetry = EnrichLedgerRetry();
  DateTime? _articleRelinkAt;

  // setState is @protected; this shim lets the flow extensions in
  // app_mobile/*.dart trigger rebuilds without tripping the analyzer.
  void _rebuild(VoidCallback fn) => setState(fn);

  Future<void> _startupOpen() async {
    try {
      await (widget.startup ?? _open)();
    } finally {
      if (!_vaultOpened.isCompleted) _vaultOpened.complete();
      if (mounted) {
        _rebuild(() => _vaultOpening = false);
      } else {
        _vaultOpening = false;
      }
    }
  }

  @override
  void initState() {
    super.initState();
    database = widget.databaseOpener != null
        ? widget.databaseOpener!()
        : Platform.environment.containsKey('FLUTTER_TEST')
        ? Future.value(null)
        : openDatabase();
    AnthorumEditingController.audioBuilder = _audioCard;
    HardwareKeyboard.instance.addHandler(_searchKey);
    _batteryMode
      ?..addListener(_batteryModeChanged)
      ..start();
    if (Platform.isMacOS && !Platform.environment.containsKey('FLUTTER_TEST')) {
      // Another device may change the wanted screenshot mode (ai.json syncs);
      // this Mac applies it. One small file read a minute.
      _screenshotsApplyTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => unawaited(_applyWantedScreenshots()),
      );
      Timer(
        const Duration(seconds: 10),
        () => unawaited(_applyWantedScreenshots()),
      );
    }
    if ((Platform.isMacOS || Platform.isWindows || Platform.isLinux) &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      // Every desktop sends its own new screenshots to the one inbox
      // (InstantUpload/Screenshots, where the phone uploads too). A PC named
      // as the screenshots host (ai.json) also pulls the inbox over the
      // vault's Nextcloud login and processes it, so the job no longer needs
      // the Mac awake.
      _screenshotsPullTimer = Timer.periodic(
        const Duration(minutes: 2),
        (_) => unawaited(_pullScreenshotsHere()),
      );
      Timer(
        const Duration(seconds: 20),
        () => unawaited(_pullScreenshotsHere()),
      );
    }
    if ((Platform.isMacOS || Platform.isWindows || Platform.isLinux) &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      // Old one-file-per-note enrichment records go into folder bundles, so
      // a first sync fetches a few hundred files instead of ten thousand.
      // Desktops only (phones sync what desktops bundled); a no-op once done.
      _enrichBundleTimer = Timer.periodic(
        const Duration(minutes: 30),
        (_) => unawaited(_bundleEnrichRecords()),
      );
      Timer(
        const Duration(minutes: 1),
        () => unawaited(_bundleEnrichRecords()),
      );
    }
    richController = AnthorumEditingController(
      source: '',
      onSourceChanged: _acceptRichSource,
      onError: _richEditorError,
      onProtectedTap: (id) => unawaited(_tapProtected(id)),
      onProtectedLongPress: (id) => unawaited(_longPressProtected(id)),
      attachmentLabel: _attachmentLabel,
      imageResolver: _readAsset,
      imageWriter: (path, bytes) => saveImageCrop(vault!.storage, path, bytes),
      resolveKind: _resolveKind,
      nextTaskId: (text) async {
        final opened = vault;
        final file = note;
        if (opened == null) throw StateError('No vault is open');
        final reserved = {
          ..._reservedTaskIds,
          for (final call in locateTypstCalls(
            richController.document.toSource(),
            names: const {'tylog.task'},
          ))
            if (taskField(call.source, 'id') case final String id) id,
        };
        _reservedTaskIds.addAll(reserved);
        final id = await opened.nextTaskId(
          text,
          reserved: _reservedTaskIds,
          // The open note covers today's IDs even while the startup index is absent.
          knownIds: {for (final task in index?.tasks ?? <TaskRef>[]) task.id},
        );
        _reservedTaskIds.add(id);
        if (!identical(vault, opened) || note != file) {
          throw StateError('The vault changed');
        }
        return id;
      },
      beforeTaskDoing: (id) async {
        final opened = vault;
        final file = note!;
        final source = richController.document.toSource();
        final task = locateTypstCalls(
          source,
          names: const {'tylog.task'},
        ).where((call) => taskField(call.source, 'id') == id).firstOrNull;
        if (task != null && taskProperties(task.source)['loan'] == true) return;
        await _queueClockMutation(() => _stopOtherDoingTasks(file));
        if (!identical(vault, opened) ||
            note != file ||
            (index?.tasks.any(
                  (t) =>
                      t.notePath != file &&
                      t.properties['loan'] != true &&
                      t.runningClock != null,
                ) ??
                false)) {
          throw StateError('Could not stop the previous task');
        }
      },
    );
    richController.onTableCellTap = (id, row, column) =>
        unawaited(_editTableCell(id, row, column));
    // Daily notes are for quick things: their tables start unlocked.
    richController.tablesLockedByDefault = () => switch (note) {
      null => null,
      final path when tableReadOnlyPath(path) => null,
      final path => !path.startsWith('daily/'),
    };
    workspace = WorkspaceController(
      taskScheduler: taskScheduler,
      isComposing: () => richController.isComposing,
      databaseForVault: _databaseForVault,
    )..addListener(_workspaceChanged);
    workspace
      ..flushEditor = _flushForLive
      ..onLiveChange = _showLiveChange;
    workspace.thisDevice = () =>
        (name: P2pNode.instance.deviceName, nodeId: P2pNode.instance.nodeId);
    workspace.enabledExtensions
      ..addListener(_updateWebClipServer)
      ..addListener(_oltSwitched);
    kindRegistry.addListener(_kindRegistryChanged);
    labResultsNotifier.addListener(_kindRegistryChanged);
    WidgetsBinding.instance.addObserver(this);
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'shareAvailable') await _handlePendingShares();
    });
    _openRequests = OpenRequests.instance.changes.listen(
      (_) => unawaited(_handleOpenRequests()),
    );
    unawaited(
      _startupOpen().then((_) async {
        await _refreshArticleJobs();
        if (Platform.isAndroid) await _handlePendingShares();
        if (Platform.isAndroid) unawaited(_autoCheckAndroidUpdate());
        await _handleOpenRequests();
      }),
    );
    if (Platform.isAndroid) {
      unawaited(
        apk_updater.androidSelfUpdatable().then(
          (value) => _androidSelfUpdatable = value,
        ),
      );
      apk_updater.onAndroidInstallFailed((message) {
        if (mounted) showSnack(context, 'Update not installed: $message');
      });
    }
    // One silent update check per launch on supported self-updating desktops.
    // Skipped under `flutter test`: it would hit GitHub and leave an unawaited
    // rootBundle/HTTP load pending past teardown, wedging the asset channel for
    // the next test (appVersion hangs).
    // Repo maps follow their default branch (FAST.9). The first tick is well
    // after startup; a tick asks GitHub only for a map not checked in 6 hours.
    if (_repoMapFollower.desktop &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      _repoMapTimer = Timer.periodic(
        const Duration(minutes: 5),
        (_) => unawaited(_followRepoMaps()),
      );
    }
    if ((Platform.isMacOS || updater.windowsSelfUpdatable()) &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_checkForUpdates(silent: true)),
      );
    }
  }

  @override
  void dispose() {
    unawaited(_stopP2p());
    unawaited(_stopClosedP2p());
    _screenshotsApplyTimer?.cancel();
    _screenshotsPullTimer?.cancel();
    _repoMapTimer?.cancel();
    _enrichBundleTimer?.cancel();
    _openGeneration++;
    _databaseController?.dispose();
    HardwareKeyboard.instance.removeHandler(_searchKey);
    _journalScroll.dispose();
    _captureFocus.dispose();
    _plainHistoryRevision.dispose();
    _shareChannel.setMethodCallHandler(null);
    unawaited(_openRequests?.cancel());
    unawaited(_webClipServer?.then((server) => server?.close()));
    workspace.enabledExtensions
      ..removeListener(_updateWebClipServer)
      ..removeListener(_oltSwitched);
    openLabTwinOn.value = false;
    _previewDebounceTimer?.cancel();
    _dueOfferTimer?.cancel();
    _batteryMode
      ?..removeListener(_batteryModeChanged)
      ..dispose();
    _semanticRefreshTimer?.cancel();
    _semantic?.dispose();
    _processingJobs.dispose();
    WidgetsBinding.instance.removeObserver(this);
    kindRegistry.removeListener(_kindRegistryChanged);
    labResultsNotifier.removeListener(_kindRegistryChanged);
    workspace
      ..removeListener(_workspaceChanged)
      ..dispose();
    richController.dispose();
    sourceController.dispose();
    unawaited(_closeDatabases());
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    try {
      await (_shutdownFuture ??= _shutdown()).timeout(
        const Duration(seconds: 3),
      );
    } catch (error, stack) {
      debugPrint('Desktop shutdown did not finish: $error\n$stack');
    }
    return AppExitResponse.exit;
  }

  Future<void> _shutdown() async {
    // The workspace saves only what it has been given.
    if (!workspace.noteIsExtension) _flushTyping();
    setState(() => _exiting = true);
    _openGeneration++;
    _previewDebounceTimer?.cancel();
    _semanticRefreshTimer?.cancel();
    _navDebounce?.cancel();
    _dueOfferTimer?.cancel();
    workspace.removeListener(_workspaceChanged);
    final semantic = _semantic;
    _semantic = null;
    // Unmount preview widgets so their owned Typst engines/documents dispose.
    final frame = WidgetsBinding.instance.endOfFrame;
    try {
      await Future.wait([
        workspace.shutdown(),
        if (semantic != null) semantic.shutdown(),
      ]);
    } finally {
      semantic?.dispose();
      await _closeDatabases();
      await frame;
    }
  }

  Future<void> _closeDatabases() =>
      _databaseCloseFuture ??= _closeOwnedDatabases();

  Future<void> _closeOwnedDatabases() async {
    await Future.wait(
      _vaultDatabases.values.map((future) => future.catchError((_) => null)),
    );
    final primary = await database.catchError((_) => null);
    // Start every close even if another connection hangs or fails.
    await Future.wait([
      for (final db in {?primary, ..._additionalDatabases})
        Future<void>.sync(
          () => (widget.databaseCloser ?? (value) => value.close())(db),
        ),
    ]);
  }

  Future<AnthorumDatabase?> _databaseForVault(VaultEntry entry) => _exiting
      ? (_vaultDatabases[entry.id] ?? Future.value(null))
      : _vaultDatabases.putIfAbsent(entry.id, () async {
          final primary = await database;
          if (primary == null || await primary.claimVault(entry.id)) {
            return primary;
          }
          if (widget.databaseOpener != null) {
            throw StateError(
              'The test database is already bound to another vault',
            );
          }
          final scoped = await openDatabaseForVault(entry.id);
          try {
            await scoped.claimVault(entry.id);
          } catch (_) {
            await scoped.close();
            rethrow;
          }
          _additionalDatabases.add(scoped);
          return scoped;
        });

  /// Removes the index of a disconnected vault from app storage: its own
  /// database file is closed and deleted; if it owns the shared database,
  /// that one is erased in place. The vault's files are not touched.
  Future<void> _dropVaultDatabase(VaultEntry entry) async {
    final pending = _vaultDatabases.remove(entry.id);
    final db = await pending?.catchError((_) => null);
    final primary = await database.catchError((_) => null);
    if (db != null && _semantic != null && identical(_semantic!.db, db)) {
      _semantic!.dispose();
      _semantic = null;
    }
    if (db != null && !identical(db, primary)) {
      _additionalDatabases.remove(db);
      await (widget.databaseCloser ?? (value) => value.close())(db);
    }
    if (primary != null && await primary.ownedBy(entry.id)) {
      await primary.eraseForNewOwner();
    }
    if (widget.databaseOpener == null) await deleteVaultDatabaseFile(entry.id);
  }

  void _kindRegistryChanged() {
    if (mounted) setState(() {});
  }

  (Vault?, int)? _labResultsRevision;

  void _workspaceChanged() {
    if (!mounted || _exiting) return;
    final revision = (vault, workspace.indexRevision);
    if (_labResultsRevision != revision) {
      _labResultsRevision = revision;
      final storage = vault?.storage;
      if (storage != null && workspace.shows(Surface.todayLabRefusals)) {
        unawaited(refreshLabResults(storage));
      } else {
        labResultsNotifier.value = const {};
      }
    }
    if (workspace.entry == null) {
      _semantic?.dispose();
      _semantic = null;
    }
    if (sourceController.text != workspace.source) {
      // A save/sync round-trip can hand back a cosmetically different but
      // semantically identical source — e.g. trailing blank lines left by an
      // exited list. Reloading the rich editor then would clobber its live
      // state, wiping the empty line the user just opened to type on. Only
      // reload when content, inline formatting, atoms or the note header changes.
      final incoming = AnthorumDocument.parse(workspace.source);
      final current = richController.document;
      final changed =
          incoming.prefix != current.prefix ||
          incoming.visibleText != current.visibleText ||
          !sameStyledText(incoming, current) ||
          !listEquals(
            locateTypstCalls(
              workspace.source,
              names: const {'tylog.task'},
            ).map((c) => c.source).toList(),
            locateTypstCalls(
              current.toSource(validate: false),
              names: const {'tylog.task'},
            ).map((c) => c.source).toList(),
          );
      sourceController.text = workspace.source;
      _controllerRevision = workspace.editRevision;
      if (changed) {
        final oldText = richController.text;
        final oldSelection = richController.selection;
        richController.foldScope = note;
        richController.loadSource(workspace.source);
        if (oldSelection.isValid && richController.text == oldText) {
          richController.selection = oldSelection;
        }
      }
    }
    if (_editorNote != (vault, note)) {
      _editorNote = (vault, note);
      _plainEditorKey = GlobalKey<VirtualPlainEditorState>();
      _plainLongEditor = shouldUseVirtualPlainEditor(richController);
    }
    if (_jobsRevision?.$1 != vault ||
        _jobsRevision?.$3 != workspace.indexRevision) {
      _queueSemanticRefresh();
    }
    final jobsRevision = (vault, syncing, workspace.indexRevision);
    if (_jobsRevision != jobsRevision) {
      _jobsRevision = jobsRevision;
      unawaited(_refreshArticleJobs());
    }
    if (index != null) {
      _queueEnrichRefresh();
      _queueArticleRelink();
      unawaited(_addScreenshotEvents());
      unawaited(_logNewArticles());
    }
    if (Platform.isAndroid) unawaited(_handlePendingShares());
    _maybeSnackNewSyncTrouble();
    _refreshPagedLibraryNotes();
    setState(() {});
  }

  void _queueSemanticRefresh() {
    _semanticRefreshTimer?.cancel();
    // Embedding notes is the heaviest background work; it waits for the end
    // of battery mode, which queues it again.
    if (_batterySaving) return;
    _semanticRefreshTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(_ensureSemanticController(refresh: true));
    });
  }

  Future<void> _ensureSemanticController({bool refresh = false}) async {
    final entry = workspace.entry;
    if (entry == null) return;
    final db = await _databaseForVault(entry);
    if (!mounted || _exiting || workspace.entry != entry || db == null) return;
    var controller = _semantic;
    if (controller == null || !identical(controller.db, db)) {
      controller?.dispose();
      final support = await getApplicationSupportDirectory();
      if (!mounted || _exiting || workspace.entry != entry) return;
      controller = SemanticSearchController(
        db: db,
        modelRoot: Directory(
          '${support.path}/models/multilingual-e5-small-ccc66d3',
        ),
      );
      _semantic = controller;
      await controller.init();
    }
    if (refresh && controller.searchable) {
      unawaited(controller.refreshNotes());
    }
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _refreshPagedLibraryNotes() {
    final opened = vault;
    if (!identical(opened, _pagedLibraryVault)) {
      _pagedLibraryVault = opened;
      _favoriteIds = const [];
      if (opened != null) {
        final initialIds = _favoriteIds;
        unawaited(
          FavoritesStore(opened.storage)
              .load()
              .then((ids) {
                if (mounted &&
                    identical(vault, opened) &&
                    identical(_favoriteIds, initialIds)) {
                  setState(() => _favoriteIds = ids);
                }
              })
              .catchError((_) {}),
        );
      }
      _pagedLibraryNotes = null;
      _pagedLibraryRevision = -1;
    }
    // Hidden Library: skip the 270 ms page decode; the pane build calls this again.
    if (mode != 'library') return;
    final revision = workspace.indexRevision;
    if (_pagedLibraryLoading || revision == _pagedLibraryRevision) return;
    _pagedLibraryRevision = revision;
    _pagedLibraryLoading = true;
    unawaited(() async {
      final notes = await _pagedPickerNotes();
      if (mounted &&
          identical(opened, vault) &&
          revision == workspace.indexRevision &&
          notes != null) {
        setState(() => _pagedLibraryNotes = notes);
      }
      _pagedLibraryLoading = false;
      if (mounted &&
          (revision != workspace.indexRevision || !identical(opened, vault))) {
        _refreshPagedLibraryNotes();
      }
    }());
  }

  void _maybeSnackNewSyncTrouble() {
    final error = syncError;
    if (error != null && error != _lastSnackedSyncError) {
      showSnack(context, 'Sync failed: $error');
    }
    _lastSnackedSyncError = error;

    final conflictCount = syncConflicts.length;
    if (conflictCount > _lastSnackedConflictCount) {
      showSnack(
        context,
        conflictCount == 1
            ? 'Sync conflict needs attention'
            : '$conflictCount sync conflicts need attention',
      );
    }
    _lastSnackedConflictCount = conflictCount;
  }

  VaultEntry? get _activeRegistryEntry {
    final registry = vaultRegistry;
    if (registry == null) return null;
    return registry.entries
        .where((entry) => entry.id == registry.activeId)
        .firstOrNull;
  }

  Directory? get _localVaultDirectory {
    return workspace.localDirectory;
  }

  Future<bool> _save({bool syncAfter = true}) async {
    if (workspace.noteIsExtension) return true;
    _flushTyping();
    // A mutation (timer Stop) moved workspace.source since the controller last
    // matched it: the controller is stale, writing it back reopens the clock.
    if (_currentSource() != workspace.source &&
        workspace.editRevision == _controllerRevision) {
      workspace.source = _currentSource();
    }
    return workspace.save(syncAfter: syncAfter);
  }

  /// Hands over what the editors still hold back: the word the keyboard is
  /// composing and the last 300 ms on a long page.
  void _flushTyping() {
    if (richController.isComposing) {
      richController.value = richController.value.copyWith(
        composing: TextRange.empty,
      );
    }
    _plainEditorKey.currentState?.flush();
  }

  /// The text of the open page as it is on the screen, in the app's own folder
  /// until the vault has it.
  void _keepUnsaved() {
    if (note == null || workspace.noteIsExtension) return;
    _flushTyping();
    workspace.keepUnsaved();
  }

  void _queueCloudSync() => workspace.queueCloudSync();

  void _startCloudPolling() => workspace.startCloudPolling();

  void _stopCloudPolling() => workspace.stopCloudPolling();

  bool get _editingRecently => workspace.editingRecently;

  /// workspace.editRevision when sourceController last held workspace.source.
  int _controllerRevision = 0;

  void _queueAutosave() {
    if (workspace.noteIsExtension) return;
    _refreshNoteAssets(_currentSource());
    UsageCounter.instance.typed(
      workspace.source.length,
      sourceController.text.length,
    );
    workspace.edit(_currentSource());
    _controllerRevision = workspace.editRevision;
  }

  String _currentSource() => sourceController.text;

  /// Vault-relative asset bytes for the open note, loaded by [_loadNoteAssets]
  /// so the synchronous [_typstFiles] can hand them to the Typst compiler.
  final Map<String, Uint8List> _noteAssetFiles = {};
  int _assetRevision = 0;
  String? _loadedAssetKey;
  Object? _loadedAssetVault;
  Future<void>? _assetLoadFuture;

  /// The `kind` of the note a `#tylog.ref-note("target")` points at, or a
  /// resolution-status sentinel; null when the index or resolver is absent.
  String? _resolveKind(String target) {
    final ix = index;
    // The retained resolver, never a fresh one: this runs once per mention chip
    // per span rebuild, and constructing a LinkResolver is O(vault). It is built
    // wherever the index is published, so it is non-null whenever `ix` is.
    final resolved = workspace.linkResolver?.resolve(target);
    if (ix == null || resolved == null) return null;
    return switch (resolved.status) {
      LinkResolutionStatus.resolved => ix.notesByPath[resolved.path]?.kind,
      // A class picked from the calendar exists before the index catches up.
      LinkResolutionStatus.unresolved =>
        workspace.feedEvents.any((e) => e.id == target)
            ? 'event'
            : 'unresolved',
      LinkResolutionStatus.ambiguous => 'ambiguous',
    };
  }

  /// Opens a `mailto:`/`http(s)` URL (e.g. an entity's email) in the OS handler.
  void _openUrl(String url) => openExternalUrl(url);

  /// Reads a vault asset (e.g. an article image) for inline rendering; null on
  /// any failure so the editor falls back to the path chip.
  Future<Uint8List?> _readAsset(String path) async {
    final v = vault;
    if (v == null) return null;
    try {
      final clean = path.replaceFirst(RegExp(r'^/+'), '');
      final pending = _pendingAttach[clean];
      if (pending != null) return await pending.readAsBytes();
      return await v.storage.readBytesNow(clean);
    } catch (_) {
      return null;
    }
  }

  /// Loads every `assets/...` image referenced by [source] into
  /// [_noteAssetFiles] (keyed with and without a leading slash) so `#image(...)`
  /// resolves at compile time. Async; triggers a rebuild when it finishes.
  Future<void> _refreshNoteAssets(String source, {bool force = false}) {
    final key = referencedAssetKey(source);
    if (!force &&
        _assetLoadFuture != null &&
        key == _loadedAssetKey &&
        identical(vault, _loadedAssetVault) &&
        referencedAssetPaths(source).every(
          (p) =>
              _noteAssetFiles.containsKey(p.replaceFirst(RegExp(r'^/+'), '')),
        )) {
      return _assetLoadFuture!;
    }
    _loadedAssetKey = key;
    _loadedAssetVault = vault;
    final revision = ++_assetRevision;
    final future = _loadNoteAssets(source, revision: revision);
    _assetLoadFuture = future;
    unawaited(future);
    return future;
  }

  Future<void> _loadNoteAssets(String source, {required int revision}) async {
    final v = vault;
    final loaded = <String, Uint8List>{};
    if (v == null) {
      if (mounted && revision == _assetRevision) {
        _noteAssetFiles.clear();
        setState(() {});
      }
      return;
    }
    final paths = referencedAssetPaths(source);
    for (final path in paths) {
      final relative = path.replaceFirst(RegExp(r'^/+'), '');
      try {
        final bytes = await v.storage.readBytes(relative);
        loaded[relative] = bytes;
        loaded['/$relative'] = bytes;
      } catch (_) {
        // Missing asset: leave it out; the compiler reports file-not-found.
      }
    }
    if (!mounted || revision != _assetRevision || vault != v) return;
    _noteAssetFiles
      ..clear()
      ..addAll(loaded);
    setState(() {});
  }

  Map<String, Uint8List> _typstFiles() {
    final project = _projectPreview;
    if (project != null && project.path == note) {
      final live = Uint8List.fromList(
        utf8.encode(withMermaidDrawings(sourceController.text)),
      );
      return {
        ...typstPackageFiles,
        ...project.files,
        project.rel: live,
        '/${project.rel}': live,
      };
    }
    final files = <String, Uint8List>{};
    // Typst resolves both root-relative and absolute forms; register each.
    void put(String path, String text) {
      final bytes = Uint8List.fromList(utf8.encode(text));
      files[path] = bytes;
      files['/$path'] = bytes;
    }

    put('_system/tylog.typ', helperSource);
    files.addAll(_noteAssetFiles);
    files.addAll(typstPackageFiles);
    if (bibliographySource.isNotEmpty) {
      put(Vault.bibliographyPath, bibliographySource);
    }
    if (zoteroBibSource.trim().isNotEmpty) {
      // A key in a project bib too would be a Typst duplicate-key error;
      // the project's copy wins.
      put(
        Vault.zoteroBibPath,
        withoutBibtexKeys(zoteroBibSource, {
          for (final bib in workspace.projectBibSources.values)
            ...bibtexKeys(bib),
        }),
      );
    }
    workspace.projectBibSources.forEach(put);
    return files;
  }

  /// Preview-only source: cited notes get a bibliography section appended so
  /// `@key` references resolve; the stored note is never modified.
  String _previewSource() {
    final project = _projectPreview;
    if (project != null && project.path == note) {
      final main = project.rel == project.mainRel
          ? withMermaidDrawings(sourceController.text)
          : utf8.decode(project.files[project.mainRel] ?? const []);
      return projectPreviewSource(main, project.rel);
    }
    final bib = bibliographySource.trim();
    return withTreeBlocks(
      withBibliography(
        withMermaidDrawings(
          // As saving does: an inserted call takes the name the page imports.
          withHelperImport(sourceController.text),
          notes: index?.notes,
        ),
        [
          if (bib.isNotEmpty && bib != '{}') '/${Vault.bibliographyPath}',
          if (zoteroBibSource.trim().isNotEmpty) '/${Vault.zoteroBibPath}',
          for (final path in workspace.projectBibSources.keys) '/$path',
        ],
      ),
    );
  }

  // Debounces the preview source by 400ms (2 s in battery mode) so a
  // recompile isn't triggered on every keystroke; the first render after entering preview/split is
  // immediate. Reset by `build()` whenever preview isn't visible.
  String _debouncedPreview(String width) {
    final live = _previewSource();
    if (_debouncedPreviewSource == null) {
      _debouncedPreviewSource = live;
      _pendingPreviewSource = live;
      _debouncedPreviewWidth = width;
      _pendingPreviewWidth = width;
      return _screenPage(live);
    }
    if (live != _pendingPreviewSource || width != _pendingPreviewWidth) {
      _pendingPreviewWidth = width;
      _pendingPreviewSource = live;
      _previewDebounceTimer?.cancel();
      _previewDebounceTimer = Timer(
        _batterySaving ? batteryPreviewDebounce : previewDebounce,
        () {
          if (!mounted) return;
          setState(() {
            _debouncedPreviewSource = live;
            _debouncedPreviewWidth = width;
          });
        },
      );
    }
    return _screenPage(_debouncedPreviewSource!);
  }

  // Notes without the Anthorum template (plain Typst, e.g. phone dailies) never
  // reach the theme, so the screen-wide page is set here as well; templated
  // notes get the same page from the theme via `tylog-page-width`.
  // ponytail: shifts Typst error line numbers by one in Preview.
  String _screenPage(String source) =>
      '#set page(width: ${_debouncedPreviewWidth}pt, height: auto, '
      'margin: 12pt); $shrinkWideFormulas\n$source';

  void _loadSource(String source) {
    sourceController.text = source;
    _controllerRevision = workspace.editRevision;
    richController.foldScope = note;
    richController.loadSource(source);
    // A table may have changed since the note was last open.
    _refreshNoteAssets(source, force: referencedDataPaths(source).isNotEmpty);
    unawaited(_refreshProjectPreview());
  }

  /// The open file's Typst project, when it sits in the project's main
  /// directory: previews compile it through the project's main file.
  ({String path, String rel, String mainRel, Map<String, Uint8List> files})?
  _projectPreview;

  Future<void> _refreshProjectPreview() async {
    final path = note;
    final v = vault;
    _projectPreview = null;
    if (path == null || v == null) return;
    final project = typstProjectFor(path, await loadTypstProjects(v.storage));
    if (project == null) return;
    final dir = projectDir(project);
    if (!path.startsWith('$dir/')) return;
    final files = await loadProjectFiles(v.storage, project);
    if (!mounted || note != path || vault != v) return;
    setState(
      () => _projectPreview = (
        path: path,
        rel: path.substring(dir.length + 1),
        mainRel: '${project.root}/${project.main}'.substring(dir.length + 1),
        files: files,
      ),
    );
  }

  void _acceptRichSource(String source) {
    if (sourceController.text == source) return;
    sourceController.text = source;
    _queueAutosave();
    _scheduleDueOffer();
  }

  void _richEditorError(Object error) {
    if (!mounted) return;
    if (error is RichEditorSyntaxError) return;
    unawaited(
      AppLog.instance?.record('editor', error, richController.lastErrorStack),
    );
    // The raw error means nothing to a reader; it goes to the app log.
    showSnack(
      context,
      "That edit couldn't be applied. Your note is unchanged.",
    );
  }

  Future<void> _queueClockMutation(Future<void> Function() action) {
    final opened = vault;
    _clockMutation = _clockMutation.then((_) async {
      try {
        await workspace.waitForMutationRefresh();
        if (!mounted || opened == null || !identical(vault, opened)) return;
        await action();
        await workspace.waitForMutationRefresh();
      } catch (error) {
        if (mounted) showSnack(context, 'Could not update that timer: $error');
      }
    });
    return _clockMutation;
  }

  Future<void> _leaveRunningTask(TaskRef running, String nextStatus) async {
    var discard = false;
    final opened = vault;
    final start = DateTime.tryParse(running.runningClock!.start);
    final elapsed = start == null
        ? Duration.zero
        : DateTime.now().difference(start);
    if (elapsed >= ClockEntry.runawayThreshold) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('This timer ran for ${trackedTime(elapsed)}'),
          content: const Text(
            'Sessions this long stay in the note but are left out of time '
            'totals. Keep it as a record, or discard it?',
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Stop and keep'),
            ),
          ],
        ),
      );
      if (choice == null || !mounted || !identical(vault, opened)) {
        return;
      }
      discard = choice;
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final entry = running.runningClock!;
    final closed = ClockEntry(start: entry.start, end: now);
    final duration = closed.elapsed;
    final misfire = duration != null && duration < ClockEntry.minimumMeaningful;
    final updated = await workspace.mutateNote(running.notePath, (source) {
      final entries = taskClocked(source, running.id);
      if (ClockEntry.latestRunning(entries) != entry) {
        throw StateError('The running session changed');
      }
      final stopped = discard || misfire
          ? setTaskClocked(
              source,
              running.id,
              entries.where((e) => e != entry).toList(),
            )
          : source;
      return applyTaskStatus(
        stopped,
        running.id,
        nextStatus,
        DateTime.parse(now),
      );
    });
    if (!updated) throw StateError('The vault changed');
    await workspace.waitForMutationRefresh();
    if (misfire && !discard && mounted) {
      showSnack(
        context,
        'Short timer session removed',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => unawaited(
            _queueClockMutation(() async {
              if (!identical(vault, opened)) return;
              final restored = await workspace.mutateNote(
                running.notePath,
                (source) => setTaskClocked(source, running.id, [
                  ...taskClocked(source, running.id),
                  closed,
                ]),
              );
              if (!restored) throw StateError('The vault changed');
            }),
          ),
        ),
      );
    }
  }

  Future<void> _stopOtherDoingTasks(String file) async {
    final now = DateTime.now().toUtc();
    for (final running
        in index?.tasks
                .where(
                  (t) => t.properties['loan'] != true && t.runningClock != null,
                )
                .toList() ??
            <TaskRef>[]) {
      // Same-note transitions are atomic inside applyTaskStatus.
      if (running.notePath == file) continue;
      final updated = await workspace.mutateNote(
        running.notePath,
        (source) => applyTaskStatus(source, running.id, 'todo', now),
      );
      if (!updated) throw StateError('The vault changed');
    }
  }

  Future<void> _setTaskStatus(TaskRef task, String nextStatus) {
    if (nextStatus == taskRemoveStatus) {
      final from = vault;
      return _queueClockMutation(
        () => removeTaskWithUndo(
          context,
          task,
          // Another vault can have the same page: Undo never writes there.
          (path, edit) async =>
              identical(vault, from) && await workspace.mutateNote(path, edit),
        ),
      );
    }
    final key = '${task.notePath}#${task.id}';
    if (nextStatus == 'doing') _stoppedKeys.remove(key);
    if (nextStatus == 'todo' && task.runningClock != null && mounted) {
      setState(() => _stoppedKeys.add(key));
    }
    // On failure the key goes too, so the pill comes back; on success the
    // refreshed index no longer has a running clock.
    return _applyTaskStatus(task, nextStatus).whenComplete(() {
      if (_stoppedKeys.remove(key) && mounted) setState(() {});
    });
  }

  Future<void> _applyTaskStatus(
    TaskRef task,
    String nextStatus,
  ) => _queueClockMutation(() async {
    if (vault == null) return;
    final file = task.notePath;
    try {
      if (nextStatus == 'doing' && task.properties['loan'] != true) {
        await _stopOtherDoingTasks(file);
      }
      final current = index?.tasks
          .where((t) => t.id == task.id && t.notePath == file)
          .firstOrNull;
      if (nextStatus == 'todo' &&
          current?.properties['loan'] != true &&
          current?.runningClock != null) {
        await _leaveRunningTask(current!, nextStatus);
        return;
      }
      final updated = await workspace.mutateNote(
        file,
        (source) => applyTaskStatus(
          source,
          task.id,
          nextStatus,
          DateTime.now().toUtc(),
        ),
      );
      if (!updated && mounted) {
        showSnack(context, 'Could not update that task: the vault changed.');
      }
    } on StateError catch (error) {
      // The task writers throw when they cannot find the call — an id the
      // index still lists but the file no longer has, or two tasks sharing an
      // id. Callers discard this future (`unawaited(onSetStatus(...))`), so
      // without this the checkbox silently did nothing and the user was told
      // nothing at all.
      if (!mounted) return;
      showSnack(context, 'Could not update that task: ${error.message}');
      return;
    } catch (error) {
      if (!mounted) return;
      showSnack(context, 'Could not update that task: $error');
      return;
    }
  });

  Future<void> _setTaskField(TaskRef task, String field, String value) async {
    try {
      final updated = await workspace.mutateNote(
        task.notePath,
        (source) => setOneTaskField(source, task.id, field, value),
      );
      if (!updated) throw StateError('The vault changed');
    } catch (error) {
      if (mounted) showSnack(context, 'Could not update that task: $error');
    }
  }

  /// Asks for a picture of [person] and puts it first on their page; the
  /// others stay.
  Future<String?> _addPersonPicture(NoteRef person) async {
    final v = vault;
    if (v == null) return null;
    if (noteLockReason(person, _headerPackPaths(person.path) ?? const {}) !=
        null) {
      showSnack(
        context,
        'Could not add a picture: ${person.title} is kept by another program.',
      );
      return null;
    }
    try {
      final paths = await pickPictures(v, 'assets/people');
      if (paths.isEmpty) return null;
      final saved = await workspace.mutateNote(
        person.path,
        (source) => replaceNoteProperty(
          source,
          picturesField,
          {
            ...paths,
            // From the page itself: the index can be older.
            ...picturePaths(
              scanNote(person.path, source).properties[picturesField],
            ),
          }.join(', '),
        ),
      );
      if (!saved) throw StateError('the vault changed');
      return paths.first;
    } catch (error) {
      if (mounted) {
        showSnack(
          context,
          'Could not add the picture: '
          '${error is StateError ? error.message : error}',
        );
      }
      return null;
    }
  }

  Future<void> _setNoteProperty(NoteRef note, String name, String value) =>
      _mutateNoteHeader(
        note,
        (source) => replaceNoteProperty(source, name, value),
      );

  /// Whether the change was written; a person is told when it was not.
  Future<bool> _mutateNoteHeader(
    NoteRef note,
    String Function(String source) transform,
  ) async {
    if (vault == null) return false;
    try {
      final updated = await workspace.mutateNote(note.path, transform);
      if (!updated && mounted) {
        showSnack(context, 'Could not update that note: the vault changed.');
      }
      return updated;
    } on NoteDeletedException {
      // The user just deleted it (e.g. a rating that deletes the article);
      // the row goes away on the index refresh.
      return false;
    } on StateError catch (error) {
      // `replaceNoteProperty` throws on a note with no managed header — four
      // in this vault. Both call sites are `unawaited(...)` dropdowns, so
      // without this the control moved, nothing was written, and the user was
      // told nothing. Same silent-failure shape as `_setTaskStatus` above.
      if (!mounted) return false;
      showSnack(context, 'Could not update that note: ${error.message}');
      return false;
    } catch (error) {
      if (!mounted) return false;
      showSnack(context, 'Could not update that note: $error');
      return false;
    }
  }

  Future<void> _setReadStatus(NoteRef note, String status) =>
      _setNoteProperty(note, 'status', status);

  Future<void> _setRelevance(NoteRef note, String relevance) =>
      _setNoteProperty(note, 'relevance', relevance);

  String? _pathForLink(String title) {
    final resolved = workspace.linkResolver?.resolve(title);
    return resolved?.status == LinkResolutionStatus.resolved
        ? resolved!.path
        : null;
  }

  LinkResolution _resolveLink(String title) {
    final ix = index;
    return ix == null
        ? LinkResolution(target: title, status: LinkResolutionStatus.unresolved)
        : resolveLink(ix, title);
  }

  Future<void> _rebuildIndex({bool force = false}) async {
    await workspace.rebuildIndex(force: force);
  }

  /// Rewrites every note the [transform] changes, but only after saying how
  /// many and taking a copy.
  ///
  /// These are one-tap tiles that write to every note in the vault, and there
  /// is no vault-level undo — the editor's history is a 100-entry in-memory
  /// stack cleared on every `setSource`. Before this, one mis-tap rewrote
  /// 3,351 files with no confirmation and nothing to recover from but the
  /// server's own versioning.
  ///
  /// The pass is computed first and applied second, so the count in the dialog
  /// is the real one rather than an estimate, and a note is only copied if it
  /// is actually about to change.
  Future<void> _runBulkRewrite({
    required String title,
    required String confirmLabel,
    required String pastTense,
    required String nothingToDo,
    required String Function(String source) transform,
  }) async {
    final v = vault;
    final ix = index;
    if (v == null || ix == null) return;

    final pending = <String>{};
    for (final note in ix.notes) {
      final source = note.path == workspace.note
          ? _currentSource()
          : await v.storage.readText(note.path);
      final updated = transform(source);
      if (updated != source) pending.add(note.path);
    }
    if (!mounted) return;
    if (pending.isEmpty) {
      showSnack(context, nothingToDo);
      return;
    }

    final count = '${pending.length} note${pending.length == 1 ? '' : 's'}';
    final confirmed = await showConfirmDialog(
      context,
      title: title,
      message:
          'This rewrites $count and cannot be undone from inside Anthorum.\n\n'
          'A copy of each note as it is now will be written to '
          '.anthorum/undo/ first.',
      confirmLabel: confirmLabel,
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    // The editor may have changed while the confirmation dialog was open.
    // Persist it before taking the undo snapshot, so the backup and the
    // subsequent mutateNote both start from the latest user-visible source.
    if (pending.contains(workspace.note) &&
        dirty &&
        !await _save(syncAfter: false)) {
      if (mounted) showSnack(context, 'Could not save the open note.');
      return;
    }

    final String undoDirectory;
    try {
      undoDirectory = await v.snapshotNotes(pending);
    } catch (error) {
      // No snapshot, no rewrite. The whole point of the copy is that it exists
      // before anything is overwritten.
      if (!mounted) return;
      showSnack(
        context,
        'Could not save a backup, so nothing was changed: $error',
      );
      return;
    }

    for (final path in pending) {
      if (!await workspace.mutateNote(path, transform)) {
        if (mounted) {
          showSnack(context, 'Rewrite stopped because the vault changed.');
        }
        return;
      }
    }
    await workspace.waitForMutationRefresh();
    if (!mounted) return;
    showSnack(context, '$pastTense $count — previous copies in $undoDirectory');
  }

  /// One-off maintenance action: folds the legacy `properties["type"]`
  /// entity classifier into `kind` across every note in the vault (see
  /// [migrateEntityTypeToKind]). Safe to run multiple times.
  Future<void> _migrateEntityTypes() => _runBulkRewrite(
    title: 'Migrate entity types',
    confirmLabel: 'Migrate',
    pastTense: 'Migrated',
    nothingToDo: 'No notes needed entity-type migration',
    transform: migrateEntityTypeToKind,
  );

  Future<void> _migrateNamespaces({String? noteId}) async {
    final v = vault;
    final ix = index;
    if (v == null || ix == null) return;
    final notes = ix.notes.toList();
    if (dirty && !await _save(syncAfter: false)) return;
    if (!mounted) return;
    if (noteId == null) {
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const AlertDialog(
            content: Row(
              children: [
                LoadingIndicator(),
                SizedBox(width: 20),
                Expanded(child: Text('Building namespace preview…')),
              ],
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }
    final plan = noteId == null
        ? await Isolate.run(() => namespacePlan(notes))
        : namespacePlan(notes, noteId: noteId);
    if (noteId == null && mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    if (noteId != null && plan.changes.isEmpty) {
      if (mounted) showSnack(context, 'This title cannot be migrated');
      return;
    }
    final lines = [
      for (final c in plan.changes)
        '${c.existingId == null ? "Create" : "Update"}: ${c.fullPath} → ${c.newTitle}${c.parentPath == null ? "" : " (parent: ${c.parentPath})"}',
      for (final title in plan.skipped) 'Skipped: $title',
    ];
    if (!mounted) return;
    final confirmed =
        noteId != null ||
        (await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Migrate namespace titles'),
                content: SizedBox(
                  width: 500,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${plan.changes.where((c) => c.existingId != null).length} updates · '
                        '${plan.changes.where((c) => c.existingId == null).length} pages to create · '
                        '${plan.skipped.length} skipped',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: kSpace12),
                      SizedBox(
                        height: 320,
                        child: SingleChildScrollView(
                          child: Text(
                            lines.isEmpty
                                ? 'No changes needed.'
                                : lines.join('\n'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel'),
                  ),
                  if (plan.changes.isNotEmpty)
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Apply'),
                    ),
                ],
              ),
            )) ==
            true;
    if (!confirmed || !mounted || vault != v) return;
    try {
      final affected = plan.changes
          .map((c) => c.existingId)
          .whereType<String>()
          .toSet();
      await v.snapshotNotes(
        notes.where((n) => affected.contains(n.id)).map((n) => n.path).toSet(),
      );
      await applyNamespacePlan(v, notes, plan, mutate: workspace.mutateNote);
      await workspace.waitForMutationRefresh();
      await workspace.refreshIndex(updateStatus: false, always: true);
      if (mounted) showSnack(context, 'Namespace migration complete');
    } catch (error) {
      if (mounted) showSnack(context, 'Namespace migration stopped: $error');
    }
  }

  /// One-off maintenance: drops the *empty* org-mode drawers and trailing
  /// empty blocks that Logseq exports carry into a note (see
  /// [stripLogseqNoise]). A drawer holding CLOCK: records is left alone — those
  /// are the user's time tracking, and this rewrites in bulk. The converter
  /// strips these now, but a re-import cannot repair the notes already on disk
  /// — the wizard skips a source whose SHA is unchanged. Safe to run more than
  /// once.
  Future<void> _stripImportNoise() => _runBulkRewrite(
    title: 'Clean up imported notes',
    confirmLabel: 'Clean up',
    pastTense: 'Cleaned',
    nothingToDo: 'No imported notes needed cleaning',
    transform: stripLogseqNoise,
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_exiting) return;
    if (state == AppLifecycleState.inactive) {
      _keepUnsaved();
      if (dirty) unawaited(_save(syncAfter: false));
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(UsageCounter.instance.flush());
      _semantic?.pause();
      _batteryMode?.pause();
      unawaited(workspace.flushSearch());
      _keepUnsaved();
      _inFront = false;
      _followLivePeers();
      // Android may kill the app inside the 400 ms autosave debounce; flush
      // pending edits now so backgrounding never loses keystrokes.
      unawaited(
        (dirty ? _save(syncAfter: false) : Future.value(true))
            .then((_) async {
              if (cloud?.isReady ?? false) {
                await _syncNow(trigger: 'background');
              }
            })
            .whenComplete(workspace.flushSearch),
      );
      // Desktops keep polling with the window closed (hide-on-close): the
      // Mac publishes revisions for the phones even when nobody looks at it.
      if (stopsPollingInBackground(defaultTargetPlatform)) _stopCloudPolling();
      // Hand off to the background worker: one catch-up run in ~1 min, then
      // the 15-min periodic keeps the vault fresh while the app is closed.
      if (Platform.isAndroid && (cloud?.isReady ?? false)) {
        unawaited(
          AndroidTreeVaultStorage.scheduleBackgroundSoon().catchError((_) {}),
        );
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _batteryMode?.start();
      _inFront = true;
      _followLivePeers();
      workspace.pushPendingInBackground();
      // The background sync or another app may have written the open page
      // while this one was out of view: typing on in the old text would
      // write over it.
      if (note case final open?) {
        unawaited(workspace.applyExternalChanges({open}));
      }
      // Desktop: other tools write into the vault folder while the app runs.
      // The folder watcher covers changes while the window is in front.
      if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
        unawaited(workspace.refreshOnFocus());
      } else if (Platform.isAndroid &&
          workspace.entry?.storageKind == 'android-tree') {
        // A shared-storage vault can be written by other apps (a sync
        // client, a file manager); the SAF walk is slow, so at most every
        // 5 min. App-storage vaults change only through the app's own sync.
        unawaited(
          workspace.refreshOnFocus(minInterval: const Duration(minutes: 5)),
        );
      }
      if (_semantic != null && !_batterySaving) {
        unawaited(_semantic!.refreshNotes());
      }
      // The UI owns the vault again; a still-pending catch-up run would only
      // contend for the lock.
      if (Platform.isAndroid) {
        unawaited(
          AndroidTreeVaultStorage.cancelBackgroundSoon().catchError((_) {}),
        );
        unawaited(_autoCheckAndroidUpdate());
      }
      _startCloudPolling();
      _rolloverTodayIfStale();
      if (cloud?.isReady ?? false) {
        if (_editingRecently) {
          _queueCloudSync();
        } else {
          unawaited(workspace.pollOnResume());
        }
      }
    }
  }

  /// If the Today note was opened before the calendar day changed (app left
  /// open or backgrounded across midnight), re-open today's note so the
  /// Today screen and header reflect the actual current day.
  void _rolloverTodayIfStale() {
    final openedAt = _todayOpenedAt;
    if (openedAt == null || note != _todayNotePath) return;
    if (!shouldRolloverToday(openedAt: openedAt, now: DateTime.now())) return;
    if (dirty) {
      // ponytail: rollover skipped while dirty; edits win
      return;
    }
    unawaited(_openToday());
  }

  /// [onAction] runs before any vault action: Settings passes its close
  /// there, so dismissing the sheet returns to Settings (AU.3).
  void _showVaults({VoidCallback? onAction}) =>
      unawaited(_showVaultsAsync(onAction: onAction));

  Future<void> _showVaultsAsync({VoidCallback? onAction}) async {
    final registry = vaultRegistry;
    void act() => onAction?.call();
    final shared = await sharedSpaces(registry?.entries ?? const []);
    final groups = await groupSpaces(registry?.entries ?? const []);
    if (!mounted) return;
    await showAppSheet<void>(
      context,
      builder: (context) => VaultsSheet(
        vaults: registry?.entries ?? const [],
        activeVaultId: registry?.activeId,
        onAddVault: () {
          act();
          if (vaultRegistry != null) unawaited(_pickVault());
        },
        onSwitchVault: (entry) {
          act();
          unawaited(_switchVault(entry));
        },
        onForgetVault: (entry) {
          act();
          unawaited(_forgetVault(entry));
        },
        onDeleteVault: (entry) {
          act();
          unawaited(_deleteVault(entry));
        },
        onMoveToAppStorage: Platform.isAndroid
            ? (entry) {
                act();
                unawaited(_moveVaultToAppStorage(entry));
              }
            : null,
        onOpenSharedFile: () {
          act();
          unawaited(_openSharedFile());
        },
        onNewGroupSpace: () {
          act();
          unawaited(_newGroupSpace());
        },
        onOpenSample:
            registry == null ||
                registry.active.storageKind == 'app-local' &&
                    registry.active.name == sampleVaultName
            ? null
            : () {
                act();
                unawaited(_openSampleVault());
              },
        sharedSubtitles: {
          for (final e in shared.entries) e.key: sharedSpaceSubtitle(e.value),
          for (final e in groups.entries) e.key: groupSpaceSubtitle(e.value),
        },
      ),
    );
  }

  Future<void> _applyWantedScreenshots() async {
    final opened = vault;
    final registry = vaultRegistry;
    final path = _localVaultDirectory?.path;
    if (opened == null || registry == null || path == null) return;
    try {
      final ai = await readAiSettings(opened.storage);
      var task = ai.screenshots;
      if (task.host != null &&
          task.host!.trim().toLowerCase() != aiDeviceName().toLowerCase()) {
        // Another device processes screenshots: stop this Mac's agents.
        if (registry.screenshotsMode != 'off') {
          await configureScreenshotsOcr(
            path,
            'off',
            registry.screenshotsTime,
            scriptsDir: registry.screenshotsFolder,
          );
          await registry.setScreenshotsOcr('off', registry.screenshotsTime);
        }
        return;
      }
      final publish = screenshotsToPublish(
        task.mode,
        await installedScreenshotMode(),
        registry.screenshotsTime,
      );
      if (publish != null) {
        await writeAiSettings(
          opened.storage,
          ai.copyWith(
            screenshots: task.copyWith(mode: publish.$1, time: publish.$2),
          ),
          device: registry.deviceId,
          deviceName: aiDeviceName(),
        );
        return;
      }
      if (!screenshotsNeedApply(
        task.mode,
        task.time,
        registry.screenshotsMode,
        registry.screenshotsTime,
      )) {
        return;
      }
      final time = task.time ?? registry.screenshotsTime;
      await configureScreenshotsOcr(
        path,
        task.mode!,
        time,
        scriptsDir: registry.screenshotsFolder,
      );
      await registry.setScreenshotsOcr(task.mode!, time);
    } catch (_) {
      // Retried next minute; the Settings status shows agent problems.
    }
  }

  Future<void> _pullScreenshotsHere() async {
    // Nothing goes into the Anthorum folder before it is chosen.
    if (AnthorumHome.homeChoicePending) return;
    _logScreenshotsPull('pass');
    final opened = vault;
    final path = _localVaultDirectory?.path;
    if (opened == null || path == null) {
      _logScreenshotsPull('no local vault open');
      return;
    }
    if (_screenshotsPulling) return;
    _screenshotsPulling = true;
    try {
      Map<String, Object?>? status;
      try {
        final text = await opened.storage.readText(
          '_system/screenshots/status.json',
        );
        status = (jsonDecode(text) as Map).cast<String, Object?>();
      } catch (_) {}
      final since = screenshotsPullSince(status);
      final cloud = workspace.cloud;
      final login = cloud != null && cloud.isReady && !cloud.isWebDav
          ? cloud
          : null;
      final home = userHome()!;
      final inbox =
          vaultRegistry?.screenshotsFolder ?? defaultScreenshotsFolder(home);
      // This device's own screenshots go to the inbox first, so the host's
      // pull (here or on another PC) processes them with the phone's. No
      // processing run recorded yet: nothing is sent, so old shots stay put.
      if (since != null) {
        String? macLocation;
        if (Platform.isMacOS) {
          try {
            final read = await Process.run('defaults', [
              'read',
              'com.apple.screencapture',
              'location',
            ]);
            if (read.exitCode == 0) macLocation = '${read.stdout}'.trim();
          } catch (_) {}
        }
        String? xdgPictures;
        String? xfceDir;
        if (Platform.isLinux) {
          try {
            xdgPictures = xdgPicturesDir(
              await File('$home/.config/user-dirs.dirs').readAsString(),
            );
          } catch (_) {}
          try {
            xfceDir = xfceScreenshotDir(
              await File(
                '$home/.config/xfce4/xfce4-screenshooter',
              ).readAsString(),
            );
          } catch (_) {}
        }
        final sources = nativeScreenshotSources(
          home,
          os: Platform.operatingSystem,
          macLocation: macLocation,
          xdgPictures: xdgPictures,
          xfceDir: xfceDir,
        ).where((s) => !s.dir.absolute.path.startsWith(inbox)).toList();
        final sent = await sendOwnScreenshots(
          config: login,
          // The Mac's Nextcloud client uploads its local copy of the inbox.
          clientFolder: Platform.isMacOS ? Directory(inbox) : null,
          sources: sources,
          since: since,
        );
        if (sent.isNotEmpty) _logScreenshotsPull('sent ${sent.length} own');
      }
      if (Platform.isMacOS) return;
      final task = (await readAiSettings(opened.storage)).screenshots;
      if (!screenshotsHostIsHere(task.host, task.mode, aiDeviceName())) {
        _logScreenshotsPull(
          'not the screenshots host (${task.host} vs ${aiDeviceName()})',
        );
        return;
      }
      // The open vault's own login (the registry entry the sync uses).
      if (login == null) {
        _logScreenshotsPull('no Nextcloud login for this vault');
        return;
      }
      final result = await pullAndProcessScreenshots(
        config: login,
        vault: path,
        folder:
            vaultRegistry?.screenshotsFolder ??
            defaultScreenshotsFolder(userHome()!),
        imagesSince: since,
        runAnyway: !_screenshotsPulledOnce,
      );
      _screenshotsPulledOnce = true;
      _logScreenshotsPull(
        result == null
            ? 'pulled; scripts missing, nothing run'
            : 'listed ${result.listed}, downloaded ${result.downloaded.length}',
      );
    } catch (error) {
      // Retried at the next pass.
      _logScreenshotsPull('failed: $error');
    } finally {
      _screenshotsPulling = false;
    }
  }

  void _logScreenshotsPull(String line) {
    // Per machine, in the OS log folder, not in the synced vault.
    if (AnthorumHome.homeChoicePending) return;
    final logs = AppPaths.resolve()?.logs;
    if (logs == null) return;
    try {
      final log = File('$logs/screenshots-pull.log');
      log.parent.createSync(recursive: true);
      if (log.existsSync() && log.lengthSync() > 1 << 20) log.deleteSync();
      log.writeAsStringSync(
        '${DateTime.now().toUtc().toIso8601String()} $line\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }

  void _insertTypstSnippet(String snippet) {
    final source = _currentSource();
    _loadSource('${source.trimRight()}\n\n$snippet\n');
    _enterView('source');
    _queueAutosave();
  }

  Set<String>? _packPaths;
  String? _packPathsFor;

  /// Installed-pack paths for the entity header's lock, read once per page;
  /// null until the first read has finished.
  Set<String>? _headerPackPaths(String path) {
    final v = vault;
    if (v != null && _packPathsFor != path) {
      _packPathsFor = path;
      unawaited(
        installedPackPaths(v.storage).then(
          (packs) {
            final known = _packPaths;
            if (mounted && (known == null || !setEquals(packs, known))) {
              setState(() => _packPaths = packs);
            }
          },
          // Unreadable pack records: the path and source rules still apply.
          onError: (Object _) {
            if (mounted && _packPaths == null) {
              setState(() => _packPaths = const {});
            }
          },
        ),
      );
    }
    return _packPaths;
  }

  ({String kind, String? partOfId})? _databaseTarget;
  ({String field, String id, String? title})? _databaseLinksTo;
  DatabaseController? _databaseController;
  DatabaseViewStore? _databaseViews;

  // Disposed after the frame: the screen still listens until it is removed.
  void _closeDatabase() {
    final controller = _databaseController;
    _databaseController = null;
    _databaseViews = null;
    _databaseTarget = null;
    if (controller != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    }
  }

  DatabaseController _databaseSource(
    String kind,
    String? partOfId,
    Set<String> packs,
    Ontology ontology,
  ) {
    return DatabaseController(
      EntityTableSource(
        kind: kind,
        partOfId: partOfId,
        notes: () => index?.notes ?? const [],
        registry: kindRegistry.value,
        ontology: ontology,
        packPaths: packs,
        mutateNote: workspace.mutateNote,
        createEntity: (name, fields) async {
          if (findExistingPage(index?.notes ?? const [], name) != null) {
            if (mounted) {
              showSnack(context, 'A page named $name already exists');
            }
            return null;
          }
          // A row added from an entity's Contains table belongs to it.
          return _writeEntityNote(
            name,
            kind,
            fields: fields,
            partOf: [?partOfId],
          );
        },
      ),
    );
  }

  Future<AddFieldStatus> _addDatabaseField({
    required String key,
    required String type,
    String? label,
    List<String> options = const [],
    bool multiple = false,
    String? range,
  }) async {
    final v = vault;
    final target = _databaseTarget;
    if (v == null || target == null) return AddFieldStatus.failed;
    final status = await addOntologyField(
      v.storage,
      kind: target.kind,
      key: key,
      type: type,
      label: label,
      options: options,
      multiple: multiple,
      range: range,
    );
    if (status != AddFieldStatus.added) return status;
    await workspace.reloadKindRegistry();
    final packs = await installedPackPaths(v.storage);
    // Same kind still open: swap in a source built on the new ontology.
    if (!mounted || _databaseTarget != target) return status;
    final old = _databaseController;
    final controller = _databaseSource(
      target.kind,
      target.partOfId,
      packs,
      kindOntology,
    );
    // The screen hands the old view and search to the new controller.
    unawaited(controller.load());
    setState(() => _databaseController = controller);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    return status;
  }

  /// News desk extension: the kind's database, with its saved views the
  /// first time (docs/modules/workers/news-desk.md).
  Future<void> _openFamilyTree() async {
    final v = vault;
    final i = index;
    if (v == null || i == null) {
      showSnack(
        context,
        'Your notes are still loading. Try again in a moment.',
      );
      return;
    }
    try {
      final board = await openFamilyTreeBoard(_familyTreeHost(v, i));
      if (!mounted) return;
      if (board == null) {
        showSnack(
          context,
          'No family tree yet: open a person and add their parents or spouse.',
        );
        return;
      }
      _openBoardScreen(context, board);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not open the family tree: $e');
    }
  }

  Future<void> _openNewsDesk(String kind) async {
    final v = vault;
    if (v == null) return;
    if (!await v.storage.exists(DatabaseViewStore.pathFor(kind))) {
      final store = DatabaseViewStore(v.storage, kind);
      await store.load();
      await store.save(newsDeskViews(kind));
    }
    await _openEntityKindTable(
      kind,
      viewId: kind == channelKind ? 'review' : 'pending',
    );
  }

  /// The peek's decision buttons for a record a news bot keeps.
  Widget? _newsDeskActions(BuildContext context, String path) {
    final v = vault;
    if (v == null || !workspace.shows(Surface.moreNewsDesk)) {
      return null;
    }
    final note = index?.notes.where((n) => n.path == path).firstOrNull;
    final owner = note?.properties['owner'];
    if (note == null ||
        owner is! String ||
        !{newsItemKind, channelKind}.contains(note.kind)) {
      return null;
    }
    return NewsDeskActions(
      key: ValueKey(path),
      storage: v.storage,
      record: note.id,
      path: path,
      kind: note.kind,
      owner: owner,
      properties: note.properties,
    );
  }

  bool _botKeeps(String kind) =>
      workspace.enabledExtensions.value.contains('news') &&
      {newsItemKind, channelKind}.contains(kind);

  Future<void> _openEntityKindTable(
    String kind, {
    String? partOfId,
    ({String field, String id, String? title})? linksTo,
    String? viewId,
  }) async {
    final v = vault;
    if (v == null) return;
    final packs = await installedPackPaths(v.storage);
    // Read before the screen is built: nothing redraws it when they arrive.
    final views = DatabaseViewStore(v.storage, kind);
    await views.load();
    if (!mounted) return;
    _closeDatabase();
    final controller = _databaseSource(kind, partOfId, packs, kindOntology);
    final opening = views.views.views.where((w) => w.id == viewId).firstOrNull;
    if (opening != null) controller.setView(opening);
    unawaited(controller.load());
    if (linksTo != null) {
      controller.showLinksTo(linksTo.field, linksTo.id, title: linksTo.title);
    }
    _databaseTarget = (kind: kind, partOfId: partOfId);
    _databaseLinksTo = linksTo;
    _databaseController = controller;
    _databaseViews = views;
    primaryDestination = 2;
    _enterView('database');
  }

  Future<void> _openPath(String path) async {
    final v = vault;
    if (v == null) return;
    await workspace.materializeEvent(path);
    await _openNote(path);
  }

  void _showEditor() {
    if (mode == 'source' || mode == 'split') {
      richController.loadSource(sourceController.text);
    }
    while (_backViews.isNotEmpty &&
        _backViews.last.knowledge == null &&
        _backViews.last.board == null &&
        const {
          'normal',
          'read',
          'preview',
          'source',
          'split',
        }.contains(_backViews.last.mode)) {
      _backViews.removeLast();
    }
    setState(() => mode = 'normal');
  }

  int _destinationGeneration = 0;

  Future<void> _showToday() async {
    if (!mounted) return;
    ++_destinationGeneration;
    _backViews.clear();
    setState(() {
      primaryDestination = 0;
      mode = 'normal';
    });
    await _openToday();
  }

  void _setEditorMode(String next) {
    if (next == 'normal') {
      _showEditor();
    } else {
      if (mode == 'normal') sourceController.text = _currentSource();
      _enterView(next);
    }
  }

  Future<void> _selectDestination(int destination, {int? libraryTab}) async {
    final place = placeOf(destination);
    if (place == kSearchPlace) {
      await _showKnowledge();
      return;
    }
    if (place == kMorePlace || !mounted) return;
    _closeDatabase();
    if (place == kJournalPlace) {
      _journalToTop();
      await _showToday();
      return;
    }
    ++_destinationGeneration;
    ++_openGeneration;
    _backViews.clear();
    setState(() {
      primaryDestination = kLibraryPlace;
      // Keep the last kind unless a shortcut requests another one.
      _libraryTab = libraryTab ?? _libraryTab;
      mode = 'library';
    });
    if (dirty) await _save();
  }

  /// ⌘K on a Mac, Ctrl+K elsewhere: Search, from any page of the shell.
  bool _searchKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyK ||
        !mounted ||
        vault == null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    final apple =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS;
    if (keys.isShiftPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed != apple ||
        keys.isControlPressed == apple) {
      return false;
    }
    unawaited(_selectDestination(kSearchPlace));
    return true;
  }

  /// What does not belong to one page: the views of the whole vault and of the
  /// extensions, then the vault itself. A page's own actions are in its app
  /// bar ([_pageActions]), making something new is in the Library
  /// ([LibraryView.adds]).
  Future<void> _showMoreMenu() async {
    final action = await showAppSheet<_ShellAction>(
      context,
      isScrollControlled: true,
      // A few short rows: not the whole width of a computer's window.
      constraints: BoxConstraints(
        maxWidth: 640,
        maxHeight:
            MediaQuery.sizeOf(context).height -
            MediaQuery.viewPaddingOf(context).top,
      ),
      builder: (context) {
        Widget tile(_ShellAction action, IconData icon, String title) =>
            AppTile(
              icon: icon,
              title: title,
              onTap: () => Navigator.pop(context, action),
            );
        // It can be opened before the vault's extensions are read,
        return ListenableBuilder(
          // or before the vault itself is open.
          listenable: Listenable.merge([
            workspace,
            workspace.enabledExtensions,
          ]),
          builder: (context, _) => AppSheet(
            title: 'More',
            children: [
              tile(_ShellAction.graph, AppIcons.graph, 'Graph'),
              // Repairs and Small models live in this sheet; Today only links
              // it on days with incoming items (FR device pass).
              if (vault != null && workspace.shows(Surface.moreReview))
                tile(_ShellAction.review, Icons.rate_review_outlined, 'Review'),
              if (vault != null && workspace.shows(Surface.moreProcessing))
                tile(
                  _ShellAction.processing,
                  Icons.hourglass_top,
                  'Processing',
                ),
              if (vault != null && workspace.shows(Surface.moreDigitisation))
                tile(_ShellAction.digitisation, AppIcons.scan, 'Digitisation'),
              if (vault != null && workspace.shows(Surface.moreNewsDesk)) ...[
                // Channels share the News desk switch (Surface.moreChannels).
                tile(_ShellAction.newsDesk, AppIcons.newsDesk, 'News desk'),
                tile(_ShellAction.channels, AppIcons.channels, 'Channels'),
              ],
              // Two taps to the tree from anywhere (persona F-004).
              if (vault != null && workspace.shows(Surface.moreFamilyTree))
                tile(_ShellAction.familyTree, AppIcons.family, 'Family tree'),
              if (vault != null && workspace.shows(Surface.moreFlashcards))
                tile(
                  _ShellAction.flashcards,
                  AppIcons.flashcards,
                  'Flashcards',
                ),
              if (vault != null)
                tile(
                  _ShellAction.yearRecap,
                  Icons.auto_awesome_outlined,
                  'Your year',
                ),
              // Problems live in Settings > Maintenance (persona audit F-020:
              // one place, fewer More entries).
              const Divider(height: kSpace16),
              tile(_ShellAction.vaults, AppIcons.folder, 'Vaults'),
              tile(_ShellAction.settings, AppIcons.settings, 'Settings'),
            ],
          ),
        );
      },
    );
    if (action == null) return;
    await _runShellAction(action);
  }

  /// The ⋮ of the open page. [favorite] and [capture] hold the two actions
  /// that have a button of their own where the app bar has room for it.
  List<ListAction> _pageActions(
    Widget linksPanel, {
    required bool favorite,
    required bool capture,
    required bool narrow,
  }) {
    final current = _currentNoteRef();
    final editor = _plainEditorKey.currentState;
    ListAction item(
      _ShellAction action,
      IconData icon,
      String label, {
      bool destructive = false,
    }) => ListAction(
      label,
      icon,
      () => unawaited(_runShellAction(action)),
      destructive: destructive,
    );
    return [
      if (narrow && editor?.canUndo == true && editor?.canRedo == true)
        ListAction('Redo', Icons.redo, editor!.redo),
      if (narrow && _historyInBar && _processingJobs.activeCount > 0)
        ListAction(
          'Processing · ${_processingJobs.activeCount}',
          Icons.hourglass_top,
          () => unawaited(_showProcessing()),
        ),
      ListAction(
        'Linked pages',
        AppIcons.link,
        () => unawaited(_showLinkedPages(linksPanel)),
      ),
      item(_ShellAction.sharePdf, Icons.ios_share, 'Share as PDF'),
      if (favorite && current != null)
        item(
          _ShellAction.favorite,
          _isFavorite(current) ? Icons.star : Icons.star_outline,
          _favoriteLabel(current),
        ),
      if (capture)
        ListAction(
          'Add a line with the time',
          Icons.more_time,
          () => unawaited(_captureTimestamp()),
        ),
      if (_projectPreview?.path == note &&
          workspace.shows(Surface.pageDocument))
        item(_ShellAction.buildProject, Icons.description_outlined, 'Document'),
      if (current?.title.contains('/') == true)
        item(
          _ShellAction.namespace,
          Icons.account_tree_outlined,
          'Convert namespace',
        ),
      // Pages had no delete on the phone, only articles and screenshots did
      // (AU.4). Daily pages are kept.
      if (current != null && canDeletePage(current.path))
        item(
          _ShellAction.deletePage,
          AppIcons.delete,
          'Delete page…',
          destructive: true,
        ),
    ];
  }

  bool _isFavorite(NoteRef page) => _favoriteIds.contains(page.id);

  String _favoriteLabel(NoteRef? page) => page != null && _isFavorite(page)
      ? 'Remove from favorites'
      : 'Add to favorites';

  /// What New in the Library makes.
  Future<void> _showLinkedPages(Widget linksPanel) => showDialog<void>(
    context: context,
    builder: (dialog) {
      _linkedPages = dialog;
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(title: const Text('Linked pages')),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                // As wide as a page's text.
                constraints: const BoxConstraints(maxWidth: 820),
                child: linksPanel,
              ),
            ),
          ),
        ),
      );
    },
  ).whenComplete(() => _linkedPages = null);

  BuildContext? _linkedPages;

  /// The page a link leads to opens under the list: the list makes way.
  void _leaveLinkedPages() {
    final dialog = _linkedPages;
    if (dialog != null && dialog.mounted) Navigator.pop(dialog);
  }

  Future<List<Uint8List>> _pickScanPhotos() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    return [for (final file in picked) await file.readAsBytes()];
  }

  Future<void> _showSemanticSearch() async {
    await _ensureSemanticController();
    final controller = _semantic;
    if (!mounted || controller == null) return;
    await showAppSheet<void>(
      context,
      builder: (context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final state = controller.state;
          final installed = state is SemanticReady || state is SemanticIndexing;
          return AppSheet(
            title: 'Semantic search',
            children: [
              Text(switch (state) {
                SemanticNotInstalled() => 'Not installed',
                SemanticDownloading(:final progress) =>
                  'Downloading ${(progress * 100).round()}%',
                SemanticIndexing(:final done, :final pending) =>
                  'Indexing: $done done, $pending pending',
                SemanticReady() => 'Ready',
                SemanticError(:final message) => 'Error: $message',
              }),
              const SizedBox(height: kSpace12),
              if (state case SemanticDownloading(:final progress)) ...[
                LinearProgressIndicator(value: progress),
                TextButton(
                  onPressed: controller.cancel,
                  child: const Text('Cancel'),
                ),
              ] else if (!installed)
                FilledButton(
                  onPressed: () async {
                    final ok = await showConfirmDialog(
                      context,
                      title: 'Download semantic model?',
                      message:
                          'It downloads once from Hugging Face and works offline afterwards.',
                      confirmLabel: 'Download',
                    );
                    if (ok) unawaited(controller.download());
                  },
                  child: const Text('Download model (252 MB)'),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _runShellAction(_ShellAction action) async {
    switch (action) {
      case _ShellAction.newsDesk || _ShellAction.channels:
        await _openNewsDesk(
          action == _ShellAction.channels ? channelKind : newsItemKind,
        );
      case _ShellAction.digitisation:
        final v = vault;
        if (v == null) return;
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => DigitisationScreen(
              storage: v.storage,
              pickPhotos: _pickScanPhotos,
              cameraFactory: scanCameraAvailable ? PluginScanCamera.new : null,
              host: ScanListHost(
                prefs: () => vaultRegistry?.shelfPrefs ?? const {},
                onPrefsChanged: _keepShelfPrefs,
                searchPaths: _searchPaths,
              ),
            ),
          ),
        );
      case _ShellAction.vaults:
        _showVaults();
      case _ShellAction.familyTree:
        await _openFamilyTree();
      case _ShellAction.flashcards:
        final v = vault;
        if (v == null) return;
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (context) => FlashcardsScreen(
              storage: v.storage,
              notes: index?.notes ?? const [],
              device: vaultRegistry?.deviceId ?? 'unknown',
              onOpenPage: (path) {
                Navigator.pop(context);
                unawaited(_openPath(path));
              },
            ),
          ),
        );
      case _ShellAction.yearRecap:
        await _openYearRecap();
      case _ShellAction.graph:
        _enterView('graph');
      case _ShellAction.split:
        sourceController.text = _currentSource();
        _enterView('split');
      case _ShellAction.favorite:
        final v = vault;
        final favoriteNote = _currentNoteRef();
        if (v == null || favoriteNote == null || _favoriteSaving) return;
        _favoriteSaving = true;
        try {
          final ids = await toggleStoredFavorite(
            FavoritesStore(v.storage),
            favoriteNote.id,
          );
          if (!mounted) return;
          setState(() => _favoriteIds = ids);
          showSnack(
            context,
            ids.contains(favoriteNote.id)
                ? 'Added to favorites'
                : 'Removed from favorites',
          );
        } catch (_) {
          if (mounted) showSnack(context, 'Could not save favorites');
        } finally {
          _favoriteSaving = false;
        }
      case _ShellAction.namespace:
        final current = _currentNoteRef();
        if (current != null) await _migrateNamespaces(noteId: current.id);
      case _ShellAction.deletePage:
        if (_currentNoteRef() case final current?) await _deletePage(current);
      case _ShellAction.sharePdf:
        await _sharePdf();
      case _ShellAction.buildProject:
        await _showDocument();
      case _ShellAction.settings:
        _showSettings();
      case _ShellAction.processing:
        await _showProcessing();
      case _ShellAction.review:
        await _showEnrichIncoming();
    }
  }

  Future<void> _openYearRecap() async {
    final storage = vault?.storage;
    if (storage == null) return;
    final now = DateTime.now();
    final year = recapYear(now);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => YearRecapPage(
          year: year,
          count: (onProgress) async {
            // Opened before the first scan is through: wait for the index.
            // Without connected vaults: those are not this person's writing.
            if (workspace.index == null) await workspace.refreshIndex();
            final pages = workspace.index;
            if (pages == null) throw StateError('The notes are not read yet');
            return (
              recap: await countYear(
                pages,
                year,
                today: now,
                read: (path) async {
                  try {
                    return await storage.readText(path);
                  } catch (_) {
                    return null;
                  }
                },
                onProgress: onProgress,
              ),
              usage: await UsageCounter.instance.of(year),
            );
          },
        ),
      ),
    );
  }

  Widget _screenshotView(NoteRef screenshot, {VoidCallback? onBack}) {
    final currentVault = vault!;
    return ScreenshotView(
      note: screenshot,
      source: _currentSource(),
      imageResolver: _readAsset,
      onEdit: () => setState(() => _editScreenshot = true),
      onBack: onBack,
      readSource: () => currentVault.storage.readText(screenshot.path),
      translationJob: (target) =>
          readTranslationJob(currentVault.storage, screenshot.path, target),
      requestTranslation: (target, language) async {
        if (!mounted || vault != currentVault) return;
        await enqueueScreenshotTranslation(
          currentVault.storage,
          notePath: screenshot.path,
          target: target,
          sourceLang: language,
        );
        _processingJobWritten(
          currentVault,
          translationJobPath(screenshot.path, target),
        );
      },
      onOpenAsPage: (language, lines) async {
        if (!mounted || vault != currentVault) return;
        final path = await createAudioTextPage(
          workspace,
          screenshot,
          language,
          lines,
        );
        if (!mounted || vault != currentVault) return;
        if (!await _openNote(path)) {
          throw StateError('Could not open text page');
        }
        unawaited(workspace.refreshIndex(always: true));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_exiting) return const SizedBox.shrink();
    if (mode != 'preview' && mode != 'split') {
      _previewDebounceTimer?.cancel();
      _previewDebounceTimer = null;
      _debouncedPreviewSource = null;
      _pendingPreviewSource = null;
      _debouncedPreviewWidth = null;
      _pendingPreviewWidth = null;
    }
    final compactHeight = MediaQuery.sizeOf(context).height < 480;
    final v = vault;
    final current = v == null || note == null ? null : note;
    final currentTitle = _currentTitle(current);
    final currentNote = _currentNoteRef();

    if (mode == 'read') {
      if (currentNote?.kind == 'screenshot' && !_editScreenshot) {
        final leave = _backViews.isEmpty ? _showEditor : _back;
        // Android's Back does what the arrow does, not leave the app.
        return PopScope<void>(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) leave();
          },
          // Messages such as Copied need a Scaffold to show on.
          child: Scaffold(body: _screenshotView(currentNote!, onBack: leave)),
        );
      }
      var savedProgress = 0.0;
      for (final r in _mergedRecent()) {
        if (r.path == current) {
          savedProgress = r.progress;
          break;
        }
      }
      _ensureReadAnnotations(current);
      return ReadingMode(
        source: _currentSource(),
        path: current,
        annotations: _readAnnotations,
        selectionActions: _readSelectionActions(current),
        onReview: current == null || _readAnnotations.isEmpty
            ? null
            : () => unawaited(_showReview(current)),
        reviewOpen: _readAnnotations.where((a) => !a.resolved).length,
        imageResolver: _readAsset,
        resolveKind: _resolveKind,
        fontScale: vaultRegistry?.readingFontScale ?? 1,
        nightMode: vaultRegistry?.readingNightMode ?? false,
        onExit: _backViews.isEmpty ? _showEditor : _back,
        onPreferencesChanged: _updateReadingPreferences,
        onProgress: _recordReadingProgress,
        onAtomTap: (source) =>
            unawaited(_handleAtomSource(source, allowEdit: false)),
        revealQuery: _searchRevealQuery,
        revealOffset: _searchRevealOffset,
        // A finished article reopens at the top, not the last line.
        initialProgress: savedProgress >= 0.98 ? 0 : savedProgress,
        canRate:
            currentNote?.kind == 'article' &&
            currentNote?.properties['rating'] == null,
        onRate: current == null
            ? null
            : (value) => _rateArticle(current, value),
      );
    }
    final backlinks = current == null
        ? const <String>[]
        : index?.backlinksByTarget[current] ?? const <String>[];
    final outgoing = current == null
        ? const <String>[]
        : index?.notesByPath[current]?.outgoingLinks ?? const <String>[];
    // Both derived once per index by the controller, not per build. The shell
    // rebuilds on every notifyListeners() — 20 swipes used to cost ~4s of CPU
    // because each rebuild re-derived the whole vault. Null until the first
    // derivation lands; every consumer below already handles that.
    final resolver = workspace.linkResolver;
    if (mode == 'graph' || mode == 'library' || mode == 'database') {
      unawaited(workspace.refreshDerived());
    }
    final communities = workspace.communities;
    final desktopManaged =
        _localVaultDirectory != null &&
        isNextcloudManagedVault(_localVaultDirectory!);
    // The pending step wins so the arrows feel instant; it clears when the
    // open lands (see [_stepDay]).
    final currentDaily = _navDay ?? _dailyDateOf(current);
    if (currentDaily != null) _loadOltForToday();
    final dayItems = currentDaily == null
        ? const <CalendarItem>[]
        : workspace.calendar
              .where(
                (item) =>
                    item.date == isoDay(currentDaily) &&
                    item.notePath != current,
              )
              .toList();
    _loadLinkStatuses(v, current, index);
    final linksPanel = LinksPanel(
      statusOf: (link) => _linkStatuses[link],
      onUndoLink: _undoLink,
      current: current,
      outgoing: outgoing,
      backlinks: backlinks,
      dayItems: dayItems,
      fileRefs: current == null
          ? const <String>[]
          : index?.notesByPath[current]?.fileRefs ?? const <String>[],
      index: index,
      resolveLink: resolver?.resolve ?? _resolveLink,
      onOpenLink: (link) {
        _leaveLinkedPages();
        unawaited(_openLink(link));
      },
      onOpenPath: (path) {
        _leaveLinkedPages();
        unawaited(_openPath(path));
      },
      onOpenFile: _openAttachment,
      onEditMetadata: _editCurrentMetadata,
    );
    final documentModes = const {
      'normal',
      'read',
      'preview',
      'source',
      'split',
    };
    // While typing the editor gets the screen: the screenshot strip, linked
    // references and mentions step aside. Placeholders keep every child's slot,
    // so the editor is not rebuilt (and the keyboard not dropped) on the switch.
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    // The Journal itself: today's page with the older days under it. A day
    // opened from it is a page with a way back.
    final journal =
        v != null &&
        mode == 'normal' &&
        primaryDestination == kJournalPlace &&
        _backViews.isEmpty &&
        _dailyDateOf(current) != null &&
        (_todayNotePath == null || current == _todayNotePath);
    final above = !journal
        ? null
        : _journalAbove(
            currentDaily!,
            ideaHub:
                !keyboardUp &&
                !compactHeight &&
                workspace.shows(Surface.todayIdeaHub),
          );
    final below = journal ? _journalBelow(v, _dailyDateOf(current)!) : null;
    final content = switch (mode) {
      _ when v == null && _vaultOpening && documentModes.contains(mode) =>
        // No spinner: start-up is short, and an endless animation would never
        // let widget tests settle.
        const AppEmptyState(
          icon: AppIcons.folderOpen,
          title: 'Opening your notes...',
          hint: 'Your notes appear in a moment.',
        ),
      _ when v == null && documentModes.contains(mode) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('No notes are open'),
            const SizedBox(height: kSpace12),
            FilledButton(
              onPressed: () => unawaited(_open()),
              child: const Text('Open notes'),
            ),
          ],
        ),
      ),
      'library' => () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _refreshPagedLibraryNotes();
        });
        return _libraryShown = _libraryPane(v, communities);
      }(),
      'graph' => _graphPane(index, current),
      'database' when _databaseController != null => SafeArea(
        bottom: false,
        child: DatabaseScreen(
          key: ValueKey(
            'links-to:${_databaseLinksTo?.field}:${_databaseLinksTo?.id}',
          ),
          leading: BackButton(onPressed: _back),
          controller: _databaseController!,
          title: pluralLabelForKind(_databaseTarget!.kind) == 'Entity'
              ? _databaseTarget!.kind
              : pluralLabelForKind(_databaseTarget!.kind),
          kind: _databaseTarget!.kind,
          icon: iconForKind(_databaseTarget!.kind),
          store: _databaseViews,
          initialLayout: _databaseController!.view.id != 'all'
              ? _databaseController!.view.layout
              : isDesktopPlatform &&
                    !Platform.environment.containsKey('FLUTTER_TEST')
              ? ViewLayout.table
              : null,
          diagram: DatabaseDiagram(
            storage: v!.storage,
            index: index,
            ontology: kindOntology,
            entityId: _databaseTarget!.partOfId,
            deviceId: vaultRegistry?.deviceId ?? 'unknown',
          ),
          onAddField: _addDatabaseField,
          pickRelation: relationPickerFor(
            notes: () => index?.notes ?? const [],
            external: () => oltEntityNotes(_oltCache),
            ontology: kindOntology,
            createNote: (title, kind) => _writeEntityNote(title, kind),
          ),
          onOpenPath: _openPath,
          onOpenUrl: _openUrl,
          recordActions: _newsDeskActions,
          // A bot keeps these records: a new one would be nobody's.
          onNew: _botKeeps(_databaseTarget!.kind)
              ? null
              : () => unawaited(
                  _createEntity(
                    initialKind: _databaseTarget!.kind,
                    partOf: [?_databaseTarget!.partOfId],
                  ).then((_) => _databaseController?.reload()),
                ),
        ),
      ),
      'preview' when !workspace.typstPackagesReady => const Center(
        child: LoadingIndicator(),
      ),
      'preview' => LayoutBuilder(
        builder: (context, constraints) => TypstDocumentViewer(
          source: _debouncedPreview(
            (constraints.maxWidth / _previewPixelsPerPt).toStringAsFixed(1),
          ),
          inputs: {'tylog-page-width': _debouncedPreviewWidth!},
          pixelsPerPt: _previewPixelsPerPt,
          pageSpacing: 0,
          pageElevation: 0,
          files: _typstFiles(),
          loadingBuilder: (_) => const Center(child: LoadingIndicator()),
          errorBuilder: (_, error) => Padding(
            padding: const EdgeInsets.all(kSpace16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SelectableText(
                    typstEngineMissing('$error') ?? 'Typst error:\n$error',
                  ),
                  if (typstEngineMissing('$error') == null)
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          unawaited(_showTypstHelp(error: error.toString())),
                      icon: const Icon(Icons.help_outline),
                      label: const Text('Explain error'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      'source' => Editor(
        key: sourceEditorKey,
        controller: sourceController,
        onChanged: _queueAutosave,
        monospace: true,
        readOnly: workspace.noteIsExtension,
        onInsert: _showMagicMenu,
      ),
      'split' => () {
        final stacked = MediaQuery.sizeOf(context).width < 600;
        return Flex(
          direction: stacked ? Axis.vertical : Axis.horizontal,
          children: [
            Expanded(
              child: Editor(
                key: sourceEditorKey,
                controller: sourceController,
                onChanged: _queueAutosave,
                monospace: true,
                readOnly: workspace.noteIsExtension,
                onInsert: _showMagicMenu,
              ),
            ),
            if (stacked)
              const Divider(height: 1)
            else
              const VerticalDivider(width: 1),
            Expanded(
              child: !workspace.typstPackagesReady
                  ? const Center(child: LoadingIndicator())
                  : LayoutBuilder(
                      builder: (context, constraints) => TypstDocumentViewer(
                        source: _debouncedPreview(
                          (constraints.maxWidth / _previewPixelsPerPt)
                              .toStringAsFixed(1),
                        ),
                        inputs: {'tylog-page-width': _debouncedPreviewWidth!},
                        pixelsPerPt: _previewPixelsPerPt,
                        pageSpacing: 0,
                        pageElevation: 0,
                        files: _typstFiles(),
                      ),
                    ),
            ),
          ],
        );
      }(),
      'normal' when currentNote?.kind == 'screenshot' && !_editScreenshot =>
        _screenshotView(currentNote!),
      'normal' when _usePlainLongEditor => () {
        final editor = VirtualPlainEditor(
          hintText: journal ? _journalHint : null,
          pageScroll: journal ? _journalScroll : null,
          above: above,
          below: below ?? const [],
          readOnly: workspace.noteIsExtension,
          key: _plainEditorKey,
          onHistoryChanged: () => _plainHistoryRevision.value++,
          source: richController.text,
          onChanged: (visibleText) {
            if (!identical(vault, v) || note != current) return;
            richController.value = TextEditingValue(
              text: visibleText,
              selection: TextSelection.collapsed(offset: visibleText.length),
            );
          },
        );
        // The Journal is as wide with a long page as with a short one.
        return journal ? ReadingWidth(child: editor) : editor;
      }(),
      'normal' => _richEditorPane(
        v,
        current,
        currentDaily,
        above: above,
        below: below,
      ),
      _ => const SizedBox.shrink(),
    };
    final isTodayDocument =
        primaryDestination == 0 &&
        documentModes.contains(mode) &&
        currentDaily != null;
    // A person/place/… note gets a Logseq-style page: an info header above the
    // body and a linked-references (backlinks) block below it. Any note that is
    // mentioned elsewhere gets the references block too.
    final isEntity =
        currentNote != null && !structuralNoteKinds.contains(currentNote.kind);
    Widget? dailyReferences;
    Widget? incomingView;
    Widget? referencesView;
    var incomingTotal = 0;
    var referenceTotal = 0;
    Widget documentContent = content;
    final citeKey = currentNote?.kind == 'paper'
        ? currentNote?.properties['citekey']
        : null;
    final citedIn = citeKey is String
        ? _citingNotes(citeKey)
        : const <String>[];
    if (mode == 'normal' &&
        currentNote != null &&
        (isEntity || backlinks.isNotEmpty || citedIn.isNotEmpty)) {
      (dailyReferences, documentContent) = _entityPage(
        currentNote,
        documentContent,
        content: content,
        backlinks: backlinks,
        citedIn: citedIn,
        citeKey: citeKey,
        currentDaily: currentDaily,
        isEntity: isEntity,
        resolver: resolver,
        keyboardUp: keyboardUp,
      );
    }
    if (mode == 'normal' && currentNote != null) {
      // Repo maps belong to the Developer extension (CX.3).
      final dev = workspace.shows(Surface.todayRepoMap);
      final own = dev ? repoOfProperties(currentNote.properties) : null;
      final named = dev
          ? _filesNamedInNote(v, richController.text)
          : const <RepoFileMention>[];
      if (own != null || named.isNotEmpty) {
        documentContent = Column(
          children: [
            if (own != null) _repoMapStrip(own),
            for (final repo in {for (final m in named) m.repo})
              _namedFilesStrip(
                GitHubRepoRef(repo.split('/').first, repo.split('/').last),
                [
                  for (final m in named)
                    if (m.repo == repo) m,
                ],
                currentNote,
              ),
            Expanded(child: documentContent),
          ],
        );
      }
    }
    if (workspace.extensionName case final name?) {
      documentContent = Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace16,
                vertical: kSpace4,
              ),
              child: Text(
                'extension · $name',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ),
          Expanded(child: documentContent),
        ],
      );
    }
    final enrichDay = _enrichDecisions;
    final enrichView = mode == 'normal' && enrichDay?.$1 == current
        ? enrichDay?.$2
        : null;
    final formatFixes = mode == 'normal' && current != null
        ? [
            for (final finding in _healthFindings)
              if (finding.path == current &&
                  finding.format?.fix != null &&
                  applyPageFix(workspace.source, finding.format!) != null)
                finding.format!,
          ]
        : const <PageFormatFinding>[];
    final reviewCount = enrichView == null
        ? 0
        : enrichLineCards(
                decisions: enrichView.decisions,
                loans: enrichView.loans,
                lines: enrichView.source.split('\n'),
                openLoans: const {},
              )
              .where(
                (card) =>
                    !(_enrichSkipped.notes[current]?.contains(card.key) ??
                        false),
              )
              .length;
    if (documentModes.contains(mode) &&
        currentNote != null &&
        currentNote.kind == 'idea' &&
        currentDaily == null) {
      documentContent = Column(
        children: [
          IdeaProperties(
            note: currentNote,
            onToggle: (enabled) async {
              try {
                final updated = await workspace.mutateNote(
                  currentNote.path,
                  (source) => setIdeaKind(currentNote.path, source, enabled),
                );
                if (!updated && context.mounted) {
                  showSnack(
                    context,
                    'Could not update that note: the vault changed.',
                  );
                }
              } catch (error) {
                if (context.mounted) {
                  showSnack(context, 'Could not update that note: $error');
                }
              }
            },
            onStatus: (value) => _setNoteProperty(currentNote, 'status', value),
          ),
          Expanded(child: documentContent),
        ],
      );
    }
    if (documentModes.contains(mode) &&
        currentDaily != null &&
        !(isTodayDocument && compactHeight)) {
      documentContent = Column(
        children: [
          // The Journal has it under its heading, in the scroll.
          if (!keyboardUp && !journal && workspace.shows(Surface.todayIdeaHub))
            _ideaHubStrip(currentDaily),
          Expanded(child: documentContent),
        ],
      );
    }
    if (documentModes.contains(mode) && currentDaily != null) {
      (
        incomingTotal,
        referenceTotal,
        incomingView,
        referencesView,
        documentContent,
      ) = _dailyPage(
        currentDaily,
        documentContent,
        current: current,
        backlinks: backlinks,
        dailyReferences: dailyReferences,
        formatFixes: formatFixes,
        reviewCount: reviewCount,
        isTodayDocument: isTodayDocument,
        keyboardUp: keyboardUp,
      );
    }
    final bodyContent = isTodayDocument
        ? PageStorage(
            bucket: _todayStorage,
            child: TodayPage(
              typing: keyboardUp,
              incomingView: incomingView,
              incomingCount: incomingTotal,
              referencesView: referencesView,
              referenceCount: referenceTotal,
              indexing: workspace.awaitingIndex,
              shownDay: currentDaily,
              onOpenDay: (day) => _stepDay(0, target: day),
              events: [
                for (final event in workspace.feedEvents)
                  CalendarItem(
                    date: event.date,
                    start: event.properties['start']?.toString(),
                    end: event.properties['end']?.toString(),
                    detail: event.properties['rooms']?.toString(),
                    source: 'ics',
                    kind: CalendarItemKind.dateRef,
                    title: event.title,
                    notePath: event.path,
                  ),
                ...noteEvents(workspace.calendar, index, workspace.feedEvents),
                ...oltCalendarOnDay(_oltCache, isoDay(currentDaily)),
              ],
              tasks: workspace.todayTasks,
              notes: index?.notesByPath ?? const {},
              onAllTasks: () => unawaited(_selectDestination(2, libraryTab: 3)),
              recent: _recentNotes(),
              editor: documentContent,
              onOpenPath: (path) {
                if (path.startsWith('olt:')) {
                  final item = oltCalendarOnDay(
                    _oltCache,
                    isoDay(currentDaily),
                  ).where((event) => event.notePath == path).firstOrNull;
                  showSnack(
                    context,
                    item == null
                        ? path
                        : '${item.title} · ${item.start ?? ''} · ${item.detail ?? ''}',
                  );
                  return;
                }
                unawaited(_openPath(path));
              },
              onSetStatus: _setTaskStatus,
              onSetField: _setTaskField,
              onReadPath: _readPath,
            ),
          )
        : documentContent;
    // Floats over the body (see workArea's Stack): transient status must
    // never take part in content layout, or every screen jumps when a sync
    // starts, changes stage, and ends.
    // Keep the Library kind menu reachable while indexing.
    final runningTask = _runningTask;
    // Two slots: the error banner is interactive (Retry) and stays pinned at
    // the top; the transient pills float at the bottom, clear of the kind menu.
    final typing = keyboardUp;
    final workArea = WorkSurface(
      gutter: mode != 'library',
      child: Stack(
        children: [
          Positioned.fill(
            // Room for the timer's bar, which lies over the page.
            bottom: runningTask == null || typing ? 0 : kTimerBarRoom,
            child: bodyContent,
          ),
          // left/right pinned on both so the MaterialBanner keeps a tight
          // width; only one vertical edge, so each shrink-wraps its height.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _statusBanner(v, error: true),
          ),
          // While the keyboard is up the editor's tool row sits at the bottom
          // of this area; the transient pills move to the top then so they
          // never cover the editing tools.
          Positioned(
            top: typing ? 0 : null,
            bottom: typing ? null : (runningTask == null ? 0 : kTimerBarRoom),
            left: 0,
            right: 0,
            child: _statusBanner(v, error: false),
          ),
          if (runningTask != null)
            Positioned(
              top: typing ? 56 : null,
              bottom: typing ? null : 0,
              left: 0,
              right: 0,
              child: _statusPill(
                key: const ValueKey('task-clock-pill'),
                interactive: true,
                child: TaskClock(
                  task: runningTask,
                  onStop: (task) => _setTaskStatus(task, 'todo'),
                  onOpen: () => unawaited(_openPath(runningTask.notePath)),
                ),
              ),
            ),
        ],
      ),
    );

    return _homeShell(
      v: v,
      journal: journal,
      currentDaily: currentDaily,
      currentTitle: currentTitle,
      // An entity page shows its kind under the title: the page itself no
      // longer repeats title and kind in a header block.
      currentSubtitle: mode == 'normal' && isEntity
          ? (labelForKind(currentNote.kind) == 'Entity'
                ? currentNote.kind
                : labelForKind(currentNote.kind))
          : null,
      desktopManaged: desktopManaged,
      documentModes: documentModes,
      keyboardUp: keyboardUp,
      linksPanel: linksPanel,
      workArea: workArea,
      compactHeight: compactHeight,
    );
  }

  String _currentTitle(String? current) => current == null
      ? 'Journal'
      : index?.notesByPath[current]?.title ??
            current.split('/').last.replaceFirst('.typ', '');

  /// A dialog text field. The app-wide theme sets `InputBorder.none` for the
  /// editor surfaces, which leaves dialog fields with no visible affordance —
  /// every dialog field goes through here so they cannot drift apart again.
  Widget _dialogField(
    TextEditingController controller, {
    required String label,
    String? hint,
    String? helper,
    bool autofocus = false,
    bool obscureText = false,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    List<String>? autofillHints,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onSubmitted,
    // URLs, logins and paths: Gboard's autocorrect otherwise splits
    // "soundingdoubts" and adds spaces after dots, even with a URL keyboard.
    bool plain = false,
  }) => TextField(
    controller: controller,
    autofocus: autofocus,
    obscureText: obscureText,
    autocorrect: !plain,
    enableSuggestions: !plain,
    keyboardType: keyboardType,
    textInputAction: textInputAction,
    autofillHints: autofillHints,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    decoration: InputDecoration(
      border: kFieldBorder,
      labelText: label,
      hintText: hint,
      helperText: helper,
    ),
  );
}

/// Whether the page's ⋮ offers Delete page… for [path]: regular pages only.
/// Daily pages, app files and the protected thesis folder are kept; articles
/// and screenshots have their own delete in the Library.
bool canDeletePage(String path) =>
    path.endsWith('.typ') &&
    !path.startsWith('daily/') &&
    !path.startsWith('_system/') &&
    !path.startsWith('projects/thesis/') &&
    !path.startsWith('articles/') &&
    !path.startsWith('screenshots/');

enum _ShellAction {
  yearRecap,
  familyTree,
  flashcards,
  digitisation,
  newsDesk,
  channels,
  favorite,
  deletePage,
  namespace,
  processing,
  vaults,
  sharePdf,
  buildProject,
  graph,
  split,
  settings,
  review,
}

List<String> _csvValues(String value) =>
    value
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
