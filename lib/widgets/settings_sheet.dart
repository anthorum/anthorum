import 'dart:async';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show isProjectVault, InstalledModule, RegistryEntry;

import 'package:material_ui/material_ui.dart';
import '../battery_mode.dart';
import '../online_access.dart';
import '../workspace_controller.dart';
import '../github/github_auth.dart' show githubToken;
import '../ai/ai_settings.dart';
import '../audio/processing_policy.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_search_field.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'find_actions.dart';
import 'incoming/incoming_screen.dart' show IncomingPart;

/// Route name prefix of Settings and its pages ([_closeSettings] in the app).
const kSettingsRoute = 'settings';

/// Where Settings search shows the page that only a Mac has.
const kOnlineAccessPath = 'AI › Online access';

// Surface: moreSettings
// Frame: settings_home
class SettingsSheet extends StatefulWidget {
  const SettingsSheet({
    super.key,
    required this.entries,
    this.openPage,
    this.calendarSettings = _noCalendars,
    this.onConfigureCalendars,
    this.onExportCalendar,
    required this.vaultPath,
    this.storage,
    this.workspace,
    required this.syncStatusSubtitle,
    this.onDevices,
    this.folderLock = false,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.onManageVaults,
    required this.onEnableReminders,
    required this.onMigrateEntityTypes,
    this.onMigrateNamespaces,
    this.onOpenPath,
    required this.onImportVault,
    required this.onInstallModule,
    this.onUpdateModule,
    this.onInstallPack,
    this.onImportHighlights,
    this.onImportBook,
    this.onRebuildIndex,
    this.onRelinkVault,
    this.onSemanticSearch,
    this.onTypstHelp,
    this.onHelp,
    this.onRecentlyDeleted,
    this.recentlyDeletedCount,
    this.onCheckForUpdates,
    this.autoUpdate,
    this.onAutoUpdateChanged,
    this.audioPolicyRead,
    this.audioPolicyWrite,
    this.onProcessAudio,
    this.onOpenProcessing,
    this.onIncoming,
    this.readAi,
    this.writeAi,
    this.readWorkers,
    this.onShareAiSetup,
    this.screenshotsMode = 'off',
    this.screenshotsTime = '03:00',
    this.onConfigureScreenshots,
    this.screenshotsFolder,
    this.onScreenshotsFolderChanged,
    this.readScreenshotsWanted,
    this.sendScreenshots,
    this.onSendScreenshotsChanged,
    this.onProcessScreenshots,
    this.readScreenshotsStatus,
    this.pdfPaper,
    this.onPdfPaperChanged,
    this.batteryMode,
    this.onBatteryModeChanged,
    this.onlineAccess,
  });

  /// Every page of Settings (`settingsSearchEntries`); the first one opens.
  final List<SettingsSearchEntry> entries;

  /// The title of the page to show at once, as Search and Help ask for it.
  final String? openPage;

  /// Asked again each time: the pages stay open while the list changes.
  final Map<String, dynamic> Function() calendarSettings;
  static Map<String, dynamic> _noCalendars() => const {};
  final Future<void> Function(Map<String, dynamic>)? onConfigureCalendars;

  /// Saves own events and dated tasks as an .ics file; null hides the row.
  final Future<void> Function()? onExportCalendar;
  final Future<AudioPolicy> Function()? audioPolicyRead;
  final Future<void> Function(AudioPolicy)? audioPolicyWrite;
  final Future<void> Function()? onProcessAudio;
  final VoidCallback? onOpenProcessing;

  /// Opens Incoming at a part of it.
  final ValueChanged<IncomingPart>? onIncoming;
  final Future<AiSettings> Function()? readAi;
  final Future<void> Function(AiSettings)? writeAi;
  final Future<List<WorkerStatus>> Function()? readWorkers;

  /// Settings > AI > Share as setup (decision 0059).
  final VoidCallback? onShareAiSetup;
  final String screenshotsMode;
  final String screenshotsTime;
  final Future<void> Function(String, String)? onConfigureScreenshots;
  final String? Function()? screenshotsFolder;
  final Future<void> Function(String)? onScreenshotsFolderChanged;
  final Future<(String, String)?> Function()? readScreenshotsWanted;
  final bool? Function()? sendScreenshots;
  final Future<void> Function(bool)? onSendScreenshotsChanged;
  final Future<void> Function()? onProcessScreenshots;
  final Future<String> Function()? readScreenshotsStatus;
  final String Function()? pdfPaper;
  final ValueChanged<String>? onPdfPaperChanged;

  /// Phones only (null elsewhere): Settings > General > Battery mode.
  final BatteryMode? batteryMode;
  final ValueChanged<BatteryModeSetting>? onBatteryModeChanged;

  /// macOS only (null elsewhere): Settings > AI > Online access.
  final OnlineAccess? onlineAccess;
  final String vaultPath;
  final VaultStorage? storage;
  final WorkspaceController? workspace;
  final String syncStatusSubtitle;

  /// Opens P2P device pairing; null hides it.
  final VoidCallback? onDevices;

  /// Shows Lock and backup (the Anthorum password and encrypted backups,
  /// docs/app-folders.md); computers only.
  final bool folderLock;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final VoidCallback onManageVaults;
  final Future<void> Function() onEnableReminders;
  final Future<void> Function() onMigrateEntityTypes;
  final Future<void> Function()? onMigrateNamespaces;
  final ValueChanged<String>? onOpenPath;
  final Future<void> Function() onImportVault;
  final Future<void> Function() onInstallModule;
  final Future<void> Function(InstalledModule)? onUpdateModule;

  /// Installs a registry pack from `owner/repo` (Extensions > Browse).
  final Future<void> Function(RegistryEntry entry)? onInstallPack;

  /// Reads a file of book highlights (Extensions > Book highlights).
  final Future<void> Function()? onImportHighlights;

  /// Reads an e-book or a PDF (Extensions > Books and PDFs).
  final Future<void> Function()? onImportBook;

  final VoidCallback? onRebuildIndex;

  final VoidCallback? onRelinkVault;

  final VoidCallback? onSemanticSearch;

  final VoidCallback? onTypstHelp;

  /// Opens Help ("How do I… and where everything is"); null hides the row.
  final VoidCallback? onHelp;

  /// Shows Recently deleted; the row shows only while something is in it.
  final Future<void> Function()? onRecentlyDeleted;
  final Future<int> Function()? recentlyDeletedCount;

  /// Check GitHub Releases for a newer build (macOS, the Windows launcher and
  /// the Android release build). Null hides the tile.
  final VoidCallback? onCheckForUpdates;

  /// Android: whether Anthorum checks for a new release about once a day.
  /// Asked each time a page opens: the answer changes while Settings is open.
  final bool Function()? autoUpdate;

  /// Turns the daily check on or off; null hides the switch.
  final ValueChanged<bool>? onAutoUpdateChanged;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  /// Read once, and again after a page that can sign in or out was open.
  /// Read only while Developer is on: nothing else shows it.
  Future<bool>? _signedIn;

  Future<bool> _readSignedIn() async => await githubToken() != null;

  String? _paperOverride;
  ThemeMode? _themeOverride;
  String _query = '';
  late SettingsSearchEntry? _selected = widget.entries.first;

  @override
  void initState() {
    super.initState();
    final asked = widget.openPage;
    if (asked == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final entry = _entries.where((e) => e.title == asked).firstOrNull;
      if (!mounted || entry == null) return;
      unawaited(_open(entry, wide: MediaQuery.sizeOf(context).width >= 900));
    });
  }

  @override
  Widget build(BuildContext context) {
    final groups = _entries
        .where((entry) => !entry.path.contains('›'))
        .toList();
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: wide
          ? Row(
              children: [
                SizedBox(width: 360, child: _home(groups, wide: true)),
                const VerticalDivider(width: 1),
                Expanded(
                  child:
                      _selected?.builder(
                        widget,
                        onPaperChanged: (paper) =>
                            setState(() => _paperOverride = paper),
                        onThemeChanged: (theme) =>
                            setState(() => _themeOverride = theme),
                      ) ??
                      const SizedBox(),
                ),
              ],
            )
          : _home(groups),
    );
  }

  /// Settings pages in this vault: the AI group shows only with the AI
  /// helpers extension on (CX.3). Without a workspace (no vault) all show.
  List<SettingsSearchEntry> get _entries {
    final workspace = widget.workspace;
    final entries = [
      for (final entry in widget.entries)
        if (entry.path != kOnlineAccessPath || widget.onlineAccess != null)
          entry,
    ];
    if (workspace == null) return entries;
    final on = workspace.enabledExtensions.value;
    final ai = workspace.shows(Surface.settingsAi);
    return [
      for (final entry in entries)
        if ((ai || (entry.path != 'AI' && !entry.path.startsWith('AI ›'))) &&
            (entry.extension == null || on.contains(entry.extension)))
          entry,
    ];
  }

  Widget _home(List<SettingsSearchEntry> groups, {bool wide = false}) {
    final entries = _query.trim().isEmpty
        ? groups
        : _entries.where((entry) => entry.matches(_query.trim())).toList();
    // Left Settings for Incoming, but looked for here.
    final asked = widget.workspace?.vault == null
        ? const <Find>[]
        : [
            for (final find in findActions(_query))
              if (incomingFinds.contains(find)) find,
          ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            kSpace16,
            kSpace8,
            kSpace16,
            kSpace4,
          ),
          child: AppSearchField(
            fieldKey: const ValueKey('settings-search'),
            hintText: 'Search settings',
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final find in asked)
                ListTile(
                  title: Text(find.title),
                  subtitle: Text('Incoming › ${find.part.label}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => widget.onIncoming?.call(find.part),
                ),
              for (final entry in entries)
                ListTile(
                  title: Text(entry.title),
                  subtitle:
                      entry.title == 'Extensions' &&
                          (_query.trim().isEmpty || entry.path == entry.title)
                      ? FutureBuilder<bool>(
                          future:
                              widget.workspace?.enabledExtensions.value
                                      .contains('dev') ??
                                  false
                              ? _signedIn ??= _readSignedIn()
                              : null,
                          builder: (context, snapshot) => Text(
                            _extensionsSummary(snapshot.data ?? false),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        )
                      : Text(
                          // A top-level page's path is just its own name.
                          _query.trim().isEmpty || entry.path == entry.title
                              ? _subtitle(entry)
                              : entry.path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(entry, wide: wide),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _subtitle(SettingsSearchEntry entry) => switch (entry.title) {
    'General' =>
      '${_themeLabel(_themeOverride ?? widget.themeMode)} · ${_paperLabel(_paperOverride ?? widget.pdfPaper?.call() ?? 'a4')}',
    'Calendars' => _calendarSummary,
    'AI' => 'Servers, audio, articles, screenshots',
    'Sync' => widget.syncStatusSubtitle,
    'Maintenance' => 'Import pages',
    'About' => 'Version, updates, help',
    _ => entry.path,
  };

  /// How many extensions are on (built-ins and sources), so the row never
  /// says None while some are on (persona audit F-013). GitHub sign-in is
  /// a Developer matter and shows only with Developer on.
  String _extensionsSummary(bool signedIn) {
    final on = widget.workspace?.enabledExtensions.value ?? const <String>{};
    final count =
        on.length +
        (widget.workspace?.mounts.where((m) => !isProjectVault(m)).length ?? 0);
    final summary = count == 0 ? 'None' : '$count on';
    return on.contains('dev')
        ? '$summary · ${signedIn ? 'signed in' : 'not signed in'}'
        : summary;
  }

  Future<void> _open(SettingsSearchEntry entry, {required bool wide}) async {
    if (wide) {
      setState(() => _selected = entry);
      return;
    }
    await Navigator.push<void>(
      context,
      // Surface: moreSettings
      MaterialPageRoute(
        settings: RouteSettings(name: entry.routeName),
        builder: (_) => entry.builder(
          widget,
          onPaperChanged: (paper) => setState(() => _paperOverride = paper),
          onThemeChanged: (theme) => setState(() => _themeOverride = theme),
        ),
      ),
    );
    if (mounted) {
      setState(() {
        _signedIn = null;
      });
    }
  }

  String get _calendarSummary {
    final count = (widget.calendarSettings()['feeds'] as List?)?.length ?? 0;
    return switch (count) {
      0 => 'None',
      1 => '1 calendar',
      _ => '$count calendars',
    };
  }

  String _themeLabel(ThemeMode mode) => switch (mode) {
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
    ThemeMode.system => 'Auto',
  };

  String _paperLabel(String paper) => switch (paper) {
    'us-letter' => 'Letter',
    'a5' => 'A5',
    'us-legal' => 'Legal',
    _ => 'A4',
  };
}

typedef SettingsPageBuilder =
    Widget Function(
      SettingsSheet settings, {
      ValueChanged<String>? onPaperChanged,
      ValueChanged<ThemeMode>? onThemeChanged,
    });

class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.title,
    required this.keywords,
    required this.path,
    required this.routeName,
    required this.builder,
    this.extension,
  });

  /// The extension whose page this is: search lists it only while that
  /// extension is on, so main Settings never shows lab or bot items in a
  /// vault that does not use them.
  final String? extension;

  final String title;
  final String keywords;
  final String path;
  final String routeName;
  final SettingsPageBuilder builder;

  bool matches(String query) =>
      '$title $keywords'.toLowerCase().contains(query.toLowerCase());
}
