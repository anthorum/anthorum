import 'dart:io';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        ShortCommand,
        Mount,
        isProjectVault,
        MountSource,
        RegistryEntry,
        InstalledModule,
        listInstalledModules,
        newsPublishMode,
        optionalBuiltInExtensions,
        builtInExtensionStarts,
        builtInExtensionSummaries,
        switchedExtensions,
        setNewsPublishMode;
import 'package:anthorum_core/values.dart' show slugify;

import '../../platform_file_actions.dart' show openExternalUrl;
import '../../bot_vault/decisions.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import '../../play_build.dart';
import '../../short_command_registry.dart';
import 'package:anthorum_ui/surfaces.dart' show Surface;
import '../../workspace_controller.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../settings_sheet.dart' show kSettingsRoute;
import 'package:anthorum_ui/date_format.dart' show shortStamp;
import 'add_repo_dialog.dart';
import 'bot_items_dialog.dart';
import 'settings_page.dart';
import 'github_sign_in.dart';
import '../../extensions.dart';
import 'commands_page.dart';
import 'extensions_browse_page.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/widgets/extension_error.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/desktop.dart';

export 'package:anthorum_ui/widgets/extension_error.dart'
    show extensionErrorText, showExtensionError;

/// How to add the browser button (Save from the web).
const kBrowserButtonGuide =
    'https://github.com/anthorum/anthorum/blob/main/browser/README.md';

/// An id for a new source called [name] that none of [taken] has.
String mountIdFor(String name, Iterable<Mount> taken) {
  final base = slugify(name, max: 35, fallback: 'extension');
  var id = base;
  for (var n = 2; taken.any((mount) => mount.id == id); n++) {
    id = '$base-$n';
  }
  return id;
}

/// The order of Settings > Extensions. Book highlights has no row of its own:
/// its import is part of Books and PDFs.
const _order = [
  'books',
  'web',
  'family',
  'flashcards',
  'research',
  'ai',
  'news',
  'scan',
];

// Frame: settings_extensions, extension_settings
class ExtensionsPage extends StatefulWidget {
  const ExtensionsPage({
    super.key,
    required this.workspace,
    this.pickDirectory,
    this.onUpdateModule,
    this.onInstallPack,
    this.onManagePacks,
    this.onImportHighlights,
    this.onImportBook,
    this.githubSignIn,
    this.only,
  });

  final WorkspaceController? workspace;

  /// Opens the sheet of installed courses and packs.
  final Future<void> Function()? onManagePacks;

  /// One extension's own page (its switch, settings, sources and short
  /// commands) instead of the Installed list. Each extension's settings live
  /// on its page, never at the bottom of the shared list (owner, 2026-12-16).
  final String? only;
  final Future<String?> Function()? pickDirectory;
  final Future<void> Function(InstalledModule)? onUpdateModule;

  /// Installs a registry pack from `owner/repo` (Browse, CX.7).
  final Future<void> Function(RegistryEntry entry)? onInstallPack;

  /// Reads a file of book highlights; its row is on that extension's page.
  final Future<void> Function()? onImportHighlights;

  /// Reads an e-book or a PDF; its row is on that extension's page.
  final Future<void> Function()? onImportBook;

  /// The GitHub account row; tests pass one that needs no keychain or `gh`.
  final Widget Function(VoidCallback onChanged)? githubSignIn;

  @override
  State<ExtensionsPage> createState() => _ExtensionsPageState();
}

class _ExtensionsPageState extends State<ExtensionsPage> {
  List<InstalledModule> _modules = [];
  bool _publishNow = false;

  /// What of the packs could not be read or checked, as a verb.
  String? _failed;

  @override
  void dispose() {
    _permissionRetry?.cancel();
    widget.workspace?.removeListener(_summaries.clear);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    widget.workspace?.addListener(_summaries.clear);
    unawaited(_loadModules());
    final storage = widget.workspace?.vault?.storage;
    if (storage != null) {
      unawaited(
        newsPublishMode(storage).then((mode) {
          if (mounted) setState(() => _publishNow = mode == 'now');
        }),
      );
    }
  }

  Future<void> _loadModules() async {
    final workspace = widget.workspace;
    final storage = workspace?.vault?.storage;
    if (workspace == null || storage == null) return;
    Future<void> load() async {
      final modules = await listInstalledModules(storage);
      if (mounted) setState(() => _modules = modules);
    }

    var doing = 'read the installed packs';
    if (_failed != null) setState(() => _failed = null);
    try {
      await load();
      doing = 'check for updates';
      await workspace.checkModuleUpdates(automatic: true);
      await load();
    } catch (error, stack) {
      // Extensions remain usable; the row says what is missing.
      unawaited(AppLog.instance?.record(doing, error, stack));
      if (mounted) setState(() => _failed = doing);
    }
  }

  DateTime? _lastRefresh;
  bool _busy = false;
  final Map<String, Future<bool>> _permissions = {};
  final Set<String> _permissionFailed = {};
  Timer? _permissionRetry;

  /// The lines of [_githubSummary], read once until the workspace changes.
  final Map<String, Future<String>> _summaries = {};

  /// A failed answer counts until the next try, half a minute later: nothing
  /// else draws the page again when the network is back.
  Future<bool> _canPush(String repo) =>
      _permissions.putIfAbsent(repo, () async {
        try {
          final client = await widget.workspace!.githubClient();
          return (await client.repoPermissions(repo))['push'] == true;
        } catch (error) {
          debugPrint('Permission of a repository not read: $error');
          _permissionFailed.add(repo);
          if (mounted) {
            _permissionRetry ??= Timer(const Duration(seconds: 30), () {
              _permissionRetry = null;
              _permissionFailed.forEach(_permissions.remove);
              _permissionFailed.clear();
              if (mounted) setState(() {});
            });
          }
          return false;
        }
      });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error, stack) {
      if (mounted) {
        showExtensionError(context, 'update extensions', error, stack);
      }
    } finally {
      _summaries.clear();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addFolder({bool bot = false}) => _run(() async {
    final path =
        await (widget.pickDirectory?.call() ?? FilePicker.getDirectoryPath());
    if (path == null) return;
    if (bot) await checkBotManifest(path);
    final workspace = widget.workspace!;
    final segments = Directory(
      path,
    ).uri.pathSegments.where((s) => s.isNotEmpty);
    final name = segments.isEmpty ? path : segments.last;
    await workspace.addMount(
      Mount(
        id: mountIdFor(name, workspace.mounts),
        name: name,
        source: MountSource(
          kind: 'folder',
          path: path,
          extra: bot ? {'botVault': true} : const {},
        ),
        push: false,
      ),
    );
  });

  Future<void> _addGitHub() async {
    final source = await askGitHubRepo(
      context,
      defaultBranch: (repo) async =>
          (await widget.workspace!.githubClient()).defaultBranch(repo),
    );
    if (source == null) return;
    await _run(() async {
      final mount = Mount(
        id: mountIdFor(source.repo, widget.workspace!.mounts),
        name: source.repo,
        source: MountSource(
          kind: 'github',
          repo: source.repo,
          ref: source.ref,
          subdir: source.subdir,
        ),
        push: false,
      );
      await widget.workspace!.addMount(mount);
      await widget.workspace!.refreshMount(mount);
    });
  }

  Future<void> _remove(Mount mount) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove ${mount.name}?',
      message: 'The source files will not be deleted.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (confirmed) {
      await _run(() => widget.workspace!.removeMount(mount.id));
    }
  }

  /// One line for a GitHub source: ref, fetched commit and time, outbox.
  Future<String> _githubSummary(
    WorkspaceController workspace,
    Mount mount,
  ) async {
    final parts = <String>[
      if (mount.source.ref case final ref? when ref.isNotEmpty) ref,
      if (mount.source.subdir case final subdir? when subdir.isNotEmpty) subdir,
    ];
    try {
      final meta = await (await workspace.mountFetcher).metadata(mount);
      final sha = meta?['sha']?.toString() ?? '';
      if (sha.isEmpty) {
        parts.add('not fetched');
      } else {
        parts.add(sha.substring(0, sha.length < 7 ? sha.length : 7));
        if (meta?['fetchedAt'] case final String fetched) {
          parts.add(shortStamp(fetched));
        }
        if (meta?['tooLarge'] case final List left when left.isNotEmpty) {
          parts.add('${left.length} over 20 MB left out');
        }
      }
      final entries = await (await workspace.githubOutbox).entriesFor(mount.id);
      final conflicts = entries.where((e) => e.state == 'conflict').length;
      parts.add('${entries.length - conflicts} pending');
      if (conflicts > 0) parts.add('$conflicts conflicts');
    } catch (_) {
      // The repo and ref still say which source this is.
    }
    return parts.join(' · ');
  }

  Widget _githubMount(WorkspaceController workspace, Mount mount) =>
      FutureBuilder<String>(
        future: _summaries[mount.id] ??= _githubSummary(workspace, mount),
        builder: (context, summary) => AppTile(
          icon: Icons.extension_outlined,
          title: mount.source.repo ?? mount.name,
          subtitle:
              summary.data ??
              [mount.source.ref, mount.source.subdir]
                  .whereType<String>()
                  .where((value) => value.isNotEmpty)
                  .join(' · '),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Refresh ${mount.name}',
                icon: const Icon(Icons.refresh),
                onPressed: _busy
                    ? null
                    : () => _run(() {
                        _permissions.remove(mount.source.repo);
                        return workspace.refreshMount(mount);
                      }),
              ),
              FutureBuilder<bool>(
                future: _canPush(mount.source.repo!),
                builder: (context, canPush) => PopupMenuButton<String>(
                  tooltip: 'More for ${mount.name}',
                  icon: const Icon(AppIcons.overflowVertical),
                  enabled: !_busy,
                  onSelected: (action) => switch (action) {
                    'edit' => _run(
                      () => workspace.setMountPush(mount, !mount.push),
                    ),
                    'push' => _run(workspace.pushPending),
                    _ => _remove(mount),
                  },
                  itemBuilder: (context) => [
                    // Surface: settingsExtensions
                    CheckedPopupMenuItem(
                      value: 'edit',
                      checked: mount.push,
                      enabled: canPush.data == true,
                      child: const Text('Allow editing (push to GitHub)'),
                    ),
                    // Surface: settingsExtensions
                    PopupMenuItem(
                      value: 'push',
                      enabled: mount.push,
                      child: const Text('Push now'),
                    ),
                    // Surface: settingsExtensions
                    const PopupMenuItem(value: 'remove', child: Text('Remove')),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  void _open(Widget page) => Navigator.push<void>(
    context,
    // Surface: settingsExtensions
    MaterialPageRoute(
      settings: const RouteSettings(name: '$kSettingsRoute/extensions'),
      builder: (_) => page,
    ),
  );

  // The label names the switch for screen readers.
  Widget _extensionSwitch(String id, Set<String> enabled) => MergeSemantics(
    child: Semantics(
      label: optionalBuiltInExtensions[id] ?? id,
      child: Switch(
        key: ValueKey('extensions-$id-switch'),
        value: enabled.contains(id),
        onChanged: widget.workspace?.vault == null || _busy
            ? null
            : (value) =>
                  _run(() => widget.workspace!.setExtensionEnabled(id, value)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    return ListenableBuilder(
      listenable: Listenable.merge([?workspace, ?workspace?.enabledExtensions]),
      builder: (context, _) {
        final enabled = workspace?.enabledExtensions.value ?? const {};
        if (widget.only case final id?) {
          return _extensionPage(id, enabled);
        }
        // One switched off by hand stays where it was, so it is found again.
        final used = workspace?.usedExtensions ?? const {};
        final here = {
          for (final id in _order)
            if (enabled.contains(id) || used.contains(id)) id,
        };
        final hasHere = here.any(extensionOffered) || _modules.isNotEmpty;
        return SettingsPage(
          title: 'Extensions',
          children: [
            Padding(
              padding: const EdgeInsets.all(kSpace8),
              child: Text(
                'An extension appears when you use it. '
                'Here you can switch one off.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            // What this vault has something for or switched on, then every
            // pack (SIM.4). A row opens the extension's own page with its
            // settings; the switch turns it on or off.
            if (hasHere || _failed != null)
              AppSection(
                title: 'In this vault',
                divider: false,
                children: [
                  for (final id in here) ?_extensionRow(id, enabled),
                  if (_failed case final failed?)
                    // Surface: settingsExtensions
                    AppTile(
                      key: const ValueKey('extensions-packs-failed'),
                      icon: AppIcons.warning,
                      title: 'Could not $failed',
                      subtitle: 'Tap to try again',
                      onTap: () => unawaited(_loadModules()),
                    ),
                  // Every installed pack: from GitHub, or made on this vault
                  // (Meu português has no GitHub source; EXT.1). Its row opens
                  // the pack's short commands.
                  for (final module in _modules)
                    AppTile(
                      key: ValueKey('extensions-pack-${module.id}'),
                      icon: Icons.school_outlined,
                      title: module.name,
                      subtitle:
                          'Version ${module.version} · ${module.github ?? 'personal'}'
                          '${module.updateAvailableVersion == null ? '' : ' · ${module.updateAvailableVersion} available'}',
                      onTap: () => _open(
                        CommandsPage(extension: module.id, title: module.name),
                      ),
                      // An icon, not a text button: a phone keeps the
                      // pack's name readable.
                      trailing:
                          module.updateAvailableVersion != null &&
                              widget.onUpdateModule != null
                          ? IconButton(
                              tooltip:
                                  'Update to ${module.updateAvailableVersion}',
                              icon: const Icon(Icons.system_update_alt),
                              onPressed: _busy
                                  ? null
                                  : () => _run(
                                      () => widget.onUpdateModule!(module),
                                    ),
                            )
                          : null,
                    ),
                ],
              ),
            if (!_order.every(here.contains))
              AppSection(
                title: 'Not used yet',
                divider: hasHere || _failed != null,
                children: [
                  for (final id in _order)
                    if (!here.contains(id))
                      ?_extensionRow(
                        id,
                        enabled,
                        line: builtInExtensionStarts[id],
                      ),
                ],
              ),
            AppSection(
              title: 'For a lab or a developer',
              children: [
                for (final id in switchedExtensions)
                  ?_extensionRow(id, enabled),
              ],
            ),
            const Divider(),
            // Surface: settingsExtensions
            AppTile(
              key: const ValueKey('extensions-get-more'),
              icon: Icons.storefront_outlined,
              title: 'Get more',
              subtitle: 'Browse extensions and add packs',
              chevron: true,
              onTap: () => unawaited(_getMore()),
            ),
          ],
        );
      },
    );
  }

  Widget? _extensionRow(String id, Set<String> enabled, {String? line}) {
    final name = optionalBuiltInExtensions[id];
    if (name == null || !extensionOffered(id)) return null;
    return AppTile(
      key: ValueKey('extensions-$id'),
      icon: extensionIcons[id] ?? Icons.extension_outlined,
      title: name,
      subtitle: line ?? builtInExtensionSummaries[id] ?? '',
      trailing: _extensionSwitch(id, enabled),
      onTap: () => _open(
        ExtensionsPage(
          workspace: widget.workspace,
          pickDirectory: widget.pickDirectory,
          onInstallPack: widget.onInstallPack,
          onImportHighlights: widget.onImportHighlights,
          onImportBook: widget.onImportBook,
          githubSignIn: widget.githubSignIn,
          only: id,
        ),
      ),
    );
  }

  /// Browse extensions and Extension packs behind one row.
  Future<void> _getMore() async {
    final manage = widget.onManagePacks;
    // Frame: extensions_get_more
    final chosen = await showAppSheet<String>(
      context,
      builder: (context) => AppSheet(
        title: 'Get more',
        children: [
          // Surface: settingsExtensions
          ListTile(
            key: const ValueKey('extensions-browse'),
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Browse extensions'),
            subtitle: const Text('Find more and see what each one adds'),
            onTap: () => Navigator.pop(context, 'browse'),
          ),
          if (manage != null)
            ListTile(
              key: const ValueKey('extensions-packs'),
              leading: const Icon(Icons.extension_outlined),
              title: Text(Surface.extensionPacks.label),
              subtitle: const Text('Manage courses or install a .anthorumpack'),
              onTap: () => Navigator.pop(context, 'packs'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (chosen == 'packs') await manage!();
    if (chosen != 'browse') return;
    _open(
      ExtensionsBrowsePage(
        workspace: widget.workspace,
        onInstallPack: widget.onInstallPack,
      ),
    );
  }

  /// One extension's page: on/off, its own settings, then its short
  /// commands. A package brings its own ([AppExtension.settings]); News
  /// desk's publish mode and bot vaults, and Developer's GitHub sources live
  /// here only.
  Widget _extensionPage(String id, Set<String> enabled) {
    final workspace = widget.workspace;
    final mounts = [
      for (final mount in workspace?.mounts ?? const <Mount>[])
        if (!isProjectVault(mount)) mount,
    ];
    bool isBot(Mount m) => m.source.extra['botVault'] == true;
    final desktop = isDesktopPlatform;
    // Settings show while the extension is on, or while it still has
    // sources (a bot vault or repo added before it was switched off).
    final hasSources =
        (id == 'dev' && mounts.any((m) => !isBot(m))) ||
        (id == 'news' && mounts.any(isBot));
    final settings = <Widget>[
      if (workspace?.mountWarning case final warning?
          when id == 'dev' || id == 'news')
        AppTile(icon: AppIcons.warning, title: warning),
      ?appExtensions.where((e) => e.id == id).firstOrNull?.settings,
      if (id == 'web' && desktop)
        // Surface: webPages
        AppTile(
          key: const ValueKey('extensions-web-button'),
          icon: Icons.extension_outlined,
          title: 'Browser button',
          subtitle: 'How to add it to Chrome, Edge, Brave or Firefox',
          trailing: const Icon(Icons.open_in_new, size: kIcon),
          onTap: () => openExternalUrl(context, kBrowserButtonGuide),
        ),
      if (id == 'books')
        AppTile(
          key: const ValueKey('extensions-books-import'),
          icon: Icons.file_upload_outlined,
          title: Surface.createBook.label,
          subtitle: 'EPUB, FB2, MOBI, AZW3 or PDF',
          onTap: workspace?.vault == null || _busy
              ? null
              : () => unawaited(widget.onImportBook?.call()),
        ),
      if (id == 'highlights' ||
          (id == 'books' && extensionOffered('highlights')))
        AppTile(
          key: const ValueKey('extensions-highlights-import'),
          icon: Icons.file_upload_outlined,
          title: Surface.bookHighlights.label,
          subtitle:
              'Kindle (My Clippings.txt), KOReader (.json) or Readwise (.csv)',
          onTap: workspace?.vault == null || _busy
              ? null
              : () => unawaited(widget.onImportHighlights?.call()),
        ),
      if (id == 'news') ...[
        // Surface: moreNewsDesk
        SwitchListTile(
          key: const ValueKey('extensions-news-publish-now'),
          contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
          secondary: const Icon(Icons.send_outlined, size: kIcon),
          title: const Text('Publish posts at once'),
          subtitle: const Text(
            'Off: Publish puts the draft in the bot\'s queue',
          ),
          value: _publishNow,
          onChanged: _busy || workspace?.vault == null
              ? null
              : (value) => _run(() async {
                  await setNewsPublishMode(
                    workspace!.vault!.storage,
                    value ? 'now' : 'queue',
                  );
                  if (mounted) setState(() => _publishNow = value);
                }),
        ),
        for (final mount in mounts)
          if (isBot(mount)) _folderMount(workspace!, mount),
        if (desktop)
          // Surface: settingsExtensions
          AppTile(
            icon: Icons.smart_toy_outlined,
            title: 'Add bot vault',
            onTap: workspace == null || _busy
                ? null
                : () => _addFolder(bot: true),
          ),
      ],
      if (id == 'dev') ...[
        (widget.githubSignIn ??
            (onChanged) => GitHubSignIn(onChanged: onChanged))(
          () => setState(_permissions.clear),
        ),
        for (final mount in mounts)
          if (mount.source.kind == 'github')
            _githubMount(workspace!, mount)
          else if (!isBot(mount))
            _folderMount(workspace!, mount),
        if (desktop)
          // Surface: settingsExtensions
          AppTile(
            icon: Icons.create_new_folder_outlined,
            title: 'Add folder',
            onTap: workspace == null || _busy ? null : _addFolder,
          ),
        // Surface: settingsExtensions
        AppTile(
          icon: Icons.code,
          title: 'Add GitHub repo',
          onTap: workspace == null || _busy ? null : _addGitHub,
        ),
      ],
      if (hasSources)
        // Surface: settingsExtensions
        AppTile(
          icon: Icons.refresh,
          title: 'Refresh',
          onTap: workspace == null || _busy
              ? null
              : () => _run(() async {
                  await workspace.reloadMounts();
                  if (mounted) setState(() => _lastRefresh = DateTime.now());
                }),
        ),
    ];
    final showSettings = enabled.contains(id) || hasSources;
    return SettingsPage(
      title: optionalBuiltInExtensions[id] ?? id,
      children: [
        AppSection(
          title: 'Extension',
          divider: false,
          children: [
            // Surface: settingsExtensions
            AppTile(
              key: ValueKey('extensions-$id'),
              icon: extensionIcons[id] ?? Icons.extension_outlined,
              title: enabled.contains(id) ? 'On' : 'Off',
              subtitle: builtInExtensionSummaries[id] ?? '',
              trailing: _extensionSwitch(id, enabled),
              // The whole On/Off row toggles, not only the switch.
              onTap: widget.workspace?.vault == null || _busy
                  ? null
                  : () => _run(
                      () => widget.workspace!.setExtensionEnabled(
                        id,
                        !enabled.contains(id),
                      ),
                    ),
            ),
          ],
        ),
        if (showSettings && settings.isNotEmpty)
          AppSection(title: 'Settings', children: settings),
        ValueListenableBuilder<List<ShortCommand>>(
          valueListenable: shortCommandRegistry,
          builder: (context, commands, _) {
            final own = commandsOf(id, commands);
            return own.isEmpty
                ? const SizedBox.shrink()
                : AppSection(
                    title: 'Short commands',
                    children: [for (final c in own) commandTile(c)],
                  );
          },
        ),
      ],
    );
  }

  /// A folder or bot vault source: its path, note count, refresh, remove.
  Widget _folderMount(WorkspaceController workspace, Mount mount) => AppTile(
    icon: Icons.extension_outlined,
    title: mount.name,
    onTap: mount.source.extra['botVault'] == true && !_busy
        ? () => _run(() => showBotItems(context, workspace, mount))
        : null,
    subtitle:
        '${mount.source.path ?? mount.source.repo ?? mount.source.kind} · '
        '${workspace.index?.notes.where((note) => note.path.startsWith('ext/${mount.id}/')).length ?? 0} pages'
        '${_lastRefresh == null ? '' : ' · ${shortStamp(_lastRefresh!.toIso8601String())}'}',
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mount.source.extra['botVault'] == true)
          IconButton(
            tooltip: 'Refresh ${mount.name}',
            icon: const Icon(Icons.refresh),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await workspace.reloadMounts();
                    await checkBotManifest(mount.source.path!);
                  }),
          ),
        IconButton(
          tooltip: 'Remove ${mount.name}',
          icon: const Icon(AppIcons.delete),
          onPressed: _busy ? null : () => _remove(mount),
        ),
      ],
    ),
  );
}
