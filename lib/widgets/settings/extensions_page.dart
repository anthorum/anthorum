import 'dart:io';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        ShortCommand,
        Mount,
        MountSource,
        UnreadableSettings,
        RegistryEntry,
        InstalledModule,
        listInstalledModules,
        newsPublishMode,
        optionalBuiltInExtensions,
        builtInExtensionSummaries,
        setNewsPublishMode;

import '../../bot_vault/decisions.dart';
import '../../github/github_client.dart' show GitHubAuthError, GitHubHttpError;
import '../../play_build.dart';
import '../../short_command_registry.dart';
import '../../surfaces.dart' show Surface;
import '../../workspace_controller.dart';
import '../ds/app_section.dart';
import '../ds/app_tile.dart';
import '../settings_sheet.dart' show kSettingsRoute;
import '../date_format.dart' show shortStamp;
import 'settings_page.dart';
import 'github_sign_in.dart';
import 'olt_page.dart';
import 'commands_page.dart';
import 'extensions_browse_page.dart';
import '../app_icons.dart';
import '../constants.dart';
import '../snack.dart';
import '../dialogs.dart';

/// How to add the browser button (Save from the web).
const kBrowserButtonGuide =
    'https://github.com/anthorum/anthorum/blob/main/browser/README.md';

/// What went wrong on this page, in words: never an exception's class name.
String extensionErrorText(Object error) => switch (error) {
  FormatException(message: 'Enter owner/repo') =>
    'Type the repository as owner/name, for example octocat/hello-world.',
  FormatException(:final message) => message,
  StateError(:final message) => message,
  GitHubAuthError() => 'Sign in with GitHub again.',
  GitHubHttpError(statusCode: 404) =>
    'GitHub did not find it. Check the name, and sign in if it is private.',
  GitHubHttpError() => 'GitHub did not accept the request. Try again later.',
  IOException() ||
  TimeoutException() => 'Could not reach the folder or the network. Try again.',
  _ => 'Try again.',
};

class ExtensionsPage extends StatefulWidget {
  const ExtensionsPage({
    super.key,
    required this.workspace,
    this.pickDirectory,
    this.onUpdateModule,
    this.onInstallPack,
    this.onImportHighlights,
    this.onImportBook,
    this.githubSignIn,
    this.only,
  });

  final WorkspaceController? workspace;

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

  @override
  void initState() {
    super.initState();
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

    try {
      await load();
      await workspace.checkModuleUpdates(automatic: true);
      await load();
    } catch (_) {
      // Extensions remain usable when a pack record cannot be read.
    }
  }

  DateTime? _lastRefresh;
  bool _busy = false;
  final Map<String, Future<bool>> _permissions = {};

  Future<bool> _canPush(String repo) =>
      _permissions.putIfAbsent(repo, () async {
        try {
          return (await (await widget.workspace!.githubClient())
                  .repoPermissions(repo))['push'] ==
              true;
        } catch (_) {
          return false;
        }
      });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        if (error is UnreadableSettings) {
          showSettingsError(context, 'Could not update extensions', error);
        } else {
          showSnack(
            context,
            'Could not update extensions. ${extensionErrorText(error)}',
          );
        }
      }
    } finally {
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
    var base = name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-');
    base = base.replaceAll(RegExp(r'^-+|-+$'), '');
    if (base.isEmpty) base = 'extension';
    if (base.length > 35) {
      base = base.substring(0, 35).replaceAll(RegExp(r'-+$'), '');
    }
    var id = base;
    var suffix = 2;
    while (workspace.mounts.any((mount) => mount.id == id)) {
      id = '$base-${suffix++}';
    }
    await workspace.addMount(
      Mount(
        id: id,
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

  Future<void> _showBotItems(Mount mount) => _run(() async {
    await checkBotManifest(mount.source.path!);
    if (!mounted) return;
    final workspace = widget.workspace!;
    final decisions = BotVaultDecisions(Directory(mount.source.path!));
    final decided = await decisions.decidedItems();
    if (!mounted) return;
    final notes =
        workspace.index?.notes
            .where(
              (note) =>
                  note.path.startsWith('ext/${mount.id}/') &&
                  (!note.path.startsWith('ext/${mount.id}/items/') ||
                      !decided.contains(
                        note.path
                            .split('/')
                            .last
                            .replaceFirst(RegExp(r'\.typ$'), ''),
                      )),
            )
            .toList() ??
        [];
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(mount.name),
          content: SizedBox(
            width: 500,
            child: notes.isEmpty
                ? const Text('No items found')
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final note in notes)
                        ListTile(
                          title: Text(note.title),
                          onTap: () async {
                            try {
                              await checkBotManifest(mount.source.path!);
                              final text = await workspace.vault!.storage
                                  .readText(note.path);
                              if (!context.mounted) return;
                              await showDialog<void>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: Text(note.title),
                                  content: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Flexible(
                                        child: SingleChildScrollView(
                                          child: SelectableText(text),
                                        ),
                                      ),
                                      if (RegExp(
                                        r'^ext/[^/]+/items/item-[a-zA-Z0-9_-]+\.typ$',
                                      ).hasMatch(note.path))
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: kSpace16,
                                          ),
                                          child: Wrap(
                                            spacing: kSpace8,
                                            runSpacing: kSpace8,
                                            children: [
                                              for (final decision in {
                                                'Accept': 'accepted',
                                                'Reject': 'rejected',
                                                'Dismiss': 'dismissed',
                                              }.entries)
                                                OutlinedButton(
                                                  onPressed: () async {
                                                    try {
                                                      final itemId = note.path
                                                          .split('/')
                                                          .last
                                                          .replaceFirst(
                                                            RegExp(r'\.typ$'),
                                                            '',
                                                          );
                                                      await BotVaultDecisions(
                                                        Directory(
                                                          mount.source.path!,
                                                        ),
                                                      ).record(
                                                        itemId,
                                                        decision.value,
                                                      );
                                                      if (context.mounted) {
                                                        setDialogState(
                                                          () => notes.remove(
                                                            note,
                                                          ),
                                                        );
                                                        Navigator.pop(context);
                                                      }
                                                    } catch (error) {
                                                      if (context.mounted) {
                                                        showSnack(
                                                          context,
                                                          'Could not send decision: $error',
                                                        );
                                                      }
                                                    }
                                                  },
                                                  child: Text(decision.key),
                                                ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: const Text('Close'),
                                    ),
                                  ],
                                ),
                              );
                            } catch (error) {
                              if (context.mounted) {
                                await showDialog<void>(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    title: const Text('Could not read item'),
                                    content: Text('$error'),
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
                          },
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  });

  Future<void> _addGitHub() async {
    final repo = TextEditingController();
    final ref = TextEditingController();
    final subdir = TextEditingController();
    final route = DialogRoute<List<String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add GitHub repo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: repo,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'owner/repo',
              ),
            ),
            TextField(
              controller: ref,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'Ref (optional)',
              ),
            ),
            TextField(
              controller: subdir,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'Subdirectory (optional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, [
              repo.text.trim(),
              ref.text.trim(),
              subdir.text.trim(),
            ]),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final result = await Navigator.of(context).push(route);
    // Dispose only after the exit transition: the fields are still painted.
    unawaited(
      route.completed.whenComplete(() {
        repo.dispose();
        ref.dispose();
        subdir.dispose();
      }),
    );
    if (result == null) return;
    await _run(() async {
      final name = result[0];
      if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(name)) {
        throw const FormatException('Enter owner/repo');
      }
      final branch = await (await widget.workspace!.githubClient())
          .defaultBranch(name);
      var base = name
          .toLowerCase()
          .replaceAll(RegExp('[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      if (base.isEmpty) base = 'extension';
      if (base.length > 35) {
        base = base.substring(0, 35).replaceAll(RegExp(r'-+$'), '');
      }
      var id = base;
      var suffix = 2;
      while (widget.workspace!.mounts.any((m) => m.id == id)) {
        id = '$base-${suffix++}';
      }
      final mount = Mount(
        id: id,
        name: name,
        source: MountSource(
          kind: 'github',
          repo: name,
          ref: result[1].isEmpty ? branch : result[1],
          subdir: result[2].isEmpty ? null : result[2],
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
        future: _githubSummary(workspace, mount),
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
                    : () => _run(() => workspace.refreshMount(mount)),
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
                    CheckedPopupMenuItem(
                      value: 'edit',
                      checked: mount.push,
                      enabled: canPush.data == true,
                      child: const Text('Allow editing (push to GitHub)'),
                    ),
                    PopupMenuItem(
                      value: 'push',
                      enabled: mount.push,
                      child: const Text('Push now'),
                    ),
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
        return SettingsPage(
          title: 'Extensions',
          children: [
            // One Installed list (CX.5): first-party extensions, then every
            // pack. A row opens the extension's own page with its settings;
            // the switch turns it on or off.
            AppSection(
              title: 'Installed',
              divider: false,
              children: [
                AppTile(
                  key: const ValueKey('extensions-browse'),
                  icon: Icons.storefront_outlined,
                  title: 'Browse extensions',
                  subtitle: 'Find more and see what each one adds',
                  chevron: true,
                  onTap: () => _open(
                    ExtensionsBrowsePage(
                      workspace: workspace,
                      onInstallPack: widget.onInstallPack,
                    ),
                  ),
                ),
                // Every first-party extension, off in a new vault (CX.2).
                for (final MapEntry(key: id, value: name)
                    in optionalBuiltInExtensions.entries)
                  if (extensionOffered(id))
                    AppTile(
                      key: ValueKey('extensions-$id'),
                      icon: extensionIcons[id] ?? Icons.extension_outlined,
                      title: name,
                      subtitle: builtInExtensionSummaries[id] ?? '',
                      trailing: _extensionSwitch(id, enabled),
                      onTap: () => _open(
                        ExtensionsPage(
                          workspace: workspace,
                          pickDirectory: widget.pickDirectory,
                          onInstallPack: widget.onInstallPack,
                          onImportHighlights: widget.onImportHighlights,
                          onImportBook: widget.onImportBook,
                          githubSignIn: widget.githubSignIn,
                          only: id,
                        ),
                      ),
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
          ],
        );
      },
    );
  }

  /// One extension's page: on/off, its own settings, then its short
  /// commands. OpenLabTwin's sign-in, News desk's publish mode and bot
  /// vaults, and Developer's GitHub sources live here only.
  Widget _extensionPage(String id, Set<String> enabled) {
    final workspace = widget.workspace;
    final mounts = workspace?.mounts ?? const <Mount>[];
    bool isBot(Mount m) => m.source.extra['botVault'] == true;
    final desktop = Platform.isLinux || Platform.isMacOS || Platform.isWindows;
    // Settings show while the extension is on, or while it still has
    // sources (a bot vault or repo added before it was switched off).
    final hasSources =
        (id == 'dev' && mounts.any((m) => !isBot(m))) ||
        (id == 'news' && mounts.any(isBot));
    final settings = <Widget>[
      if (workspace?.mountWarning case final warning?
          when id == 'dev' || id == 'news')
        AppTile(icon: AppIcons.warning, title: warning),
      if (id == 'olt') const OltSection(),
      if (id == 'web' && desktop)
        AppTile(
          key: const ValueKey('extensions-web-button'),
          icon: Icons.extension_outlined,
          title: 'Browser button',
          subtitle: 'How to add it to Chrome, Edge, Brave or Firefox',
          trailing: const Icon(Icons.open_in_new, size: kIcon),
          onTap: () => unawaited(launchUrl(Uri.parse(kBrowserButtonGuide))),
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
      if (id == 'highlights')
        AppTile(
          key: const ValueKey('extensions-highlights-import'),
          icon: Icons.file_upload_outlined,
          title: 'Import highlights',
          subtitle:
              'Kindle (My Clippings.txt), KOReader (.json) or Readwise (.csv)',
          onTap: workspace?.vault == null || _busy
              ? null
              : () => unawaited(widget.onImportHighlights?.call()),
        ),
      if (id == 'news') ...[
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
          AppTile(
            icon: Icons.create_new_folder_outlined,
            title: 'Add folder',
            onTap: workspace == null || _busy ? null : _addFolder,
          ),
        AppTile(
          icon: Icons.code,
          title: 'Add GitHub repo',
          onTap: workspace == null || _busy ? null : _addGitHub,
        ),
      ],
      if (hasSources)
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
        ? () => _showBotItems(mount)
        : null,
    subtitle:
        '${mount.source.path ?? mount.source.repo ?? mount.source.kind} · '
        '${workspace.index?.notes.where((note) => note.path.startsWith('ext/${mount.id}/')).length ?? 0} notes'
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
