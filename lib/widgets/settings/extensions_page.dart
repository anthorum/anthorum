import 'dart:io';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        Mount,
        MountSource,
        InstalledModule,
        listInstalledModules,
        newsPublishMode,
        optionalBuiltInExtensions,
        builtInExtensionSummaries,
        setNewsPublishMode;

import '../../bot_vault/decisions.dart';
import '../../workspace_controller.dart';
import '../ds/app_section.dart';
import '../ds/app_tile.dart';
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

class ExtensionsPage extends StatefulWidget {
  const ExtensionsPage({
    super.key,
    required this.workspace,
    this.pickDirectory,
    this.onUpdateModule,
    this.onInstallPack,
    this.githubSignIn,
  });

  final WorkspaceController? workspace;
  final Future<String?> Function()? pickDirectory;
  final Future<void> Function(InstalledModule)? onUpdateModule;

  /// Installs a registry pack from `owner/repo` (Browse, CX.7).
  final Future<void> Function(String repo)? onInstallPack;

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
        showSnack(context, 'Could not update extensions: $error');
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

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    return ListenableBuilder(
      listenable: Listenable.merge([?workspace, ?workspace?.enabledExtensions]),
      builder: (context, _) {
        final enabled = workspace?.enabledExtensions.value ?? const {};
        final oltOn = enabled.contains('olt');
        final newsOn = enabled.contains('news');
        // GitHub sources, folders and bot vaults are Developer tools; a
        // vault that already has one keeps seeing it.
        final sourcesOn =
            enabled.contains('dev') || (workspace?.mounts.isNotEmpty ?? false);
        return SettingsPage(
          title: 'Extensions',
          children: [
            // One Installed list (CX.5): first-party extensions as
            // switches, then every pack, so nothing is split by origin.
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
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ExtensionsBrowsePage(
                        workspace: workspace,
                        onInstallPack: widget.onInstallPack,
                      ),
                    ),
                  ),
                ),
                // Every first-party extension, off in a new vault (CX.2).
                for (final MapEntry(key: id, value: name)
                    in optionalBuiltInExtensions.entries)
                  SwitchListTile(
                    key: ValueKey('extensions-$id'),
                    secondary: Icon(extensionIcons[id], size: kIcon),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: kSpace8,
                    ),
                    title: Text(name),
                    subtitle: Text(builtInExtensionSummaries[id] ?? ''),
                    value: enabled.contains(id),
                    onChanged: workspace?.vault == null || _busy
                        ? null
                        : (value) => _run(
                            () => workspace!.setExtensionEnabled(id, value),
                          ),
                  ),
                if (newsOn)
                  SwitchListTile(
                    key: const ValueKey('extensions-news-publish-now'),
                    contentPadding: const EdgeInsets.only(
                      left: kSpace24 + kSpace24,
                      right: kSpace8,
                    ),
                    title: const Text('Publish posts at once'),
                    subtitle: const Text(
                      'Off: Publish puts the draft in the bot\'s queue',
                    ),
                    value: _publishNow,
                    onChanged: _busy
                        ? null
                        : (value) => _run(() async {
                            await setNewsPublishMode(
                              workspace!.vault!.storage,
                              value ? 'now' : 'queue',
                            );
                            if (mounted) setState(() => _publishNow = value);
                          }),
                  ),
                // Every installed pack: from GitHub, or made on this vault
                // (Meu português has no GitHub source; EXT.1).
                for (final module in _modules)
                  AppTile(
                    icon: Icons.school_outlined,
                    title: module.name,
                    subtitle:
                        'Version ${module.version} · ${module.github ?? 'personal'}'
                        '${module.updateAvailableVersion == null ? '' : ' · ${module.updateAvailableVersion} available'}',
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
                AppTile(
                  key: const ValueKey('extensions-short-commands'),
                  icon: Icons.keyboard_outlined,
                  title: 'Short commands',
                  subtitle: 'What / offers in a note, per extension',
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => const CommandsPage()),
                  ),
                ),
              ],
            ),
            if (sourcesOn || oltOn)
              AppSection(
                title: 'Sources',
                children: [
                  if (workspace?.mountWarning case final warning?)
                    AppTile(icon: AppIcons.warning, title: warning),
                  if (sourcesOn)
                    (widget.githubSignIn ??
                        (onChanged) => GitHubSignIn(onChanged: onChanged))(
                      () => setState(_permissions.clear),
                    ),
                  if (oltOn) const OltSection(),
                  if (workspace != null && sourcesOn)
                    for (final mount in workspace.mounts)
                      if (mount.source.kind == 'github')
                        _githubMount(workspace, mount)
                      else
                        AppTile(
                          icon: Icons.extension_outlined,
                          title: mount.name,
                          onTap:
                              mount.source.extra['botVault'] == true && !_busy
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
                                          await checkBotManifest(
                                            mount.source.path!,
                                          );
                                        }),
                                ),
                              IconButton(
                                tooltip: 'Remove ${mount.name}',
                                icon: const Icon(AppIcons.delete),
                                onPressed: _busy ? null : () => _remove(mount),
                              ),
                            ],
                          ),
                        ),
                  if (sourcesOn &&
                      (Platform.isLinux ||
                          Platform.isMacOS ||
                          Platform.isWindows))
                    AppTile(
                      icon: Icons.smart_toy_outlined,
                      title: 'Add bot vault',
                      onTap: workspace == null || _busy
                          ? null
                          : () => _addFolder(bot: true),
                    ),
                  if (sourcesOn &&
                      (Platform.isLinux ||
                          Platform.isMacOS ||
                          Platform.isWindows))
                    AppTile(
                      icon: Icons.create_new_folder_outlined,
                      title: 'Add folder',
                      onTap: workspace == null || _busy ? null : _addFolder,
                    ),
                  if (sourcesOn)
                    AppTile(
                      icon: Icons.code,
                      title: 'Add GitHub repo',
                      onTap: workspace == null || _busy ? null : _addGitHub,
                    ),
                  if (sourcesOn)
                    AppTile(
                      icon: Icons.refresh,
                      title: 'Refresh',
                      onTap: workspace == null || _busy
                          ? null
                          : () => _run(() async {
                              await workspace.reloadMounts();
                              if (mounted) {
                                setState(() => _lastRefresh = DateTime.now());
                              }
                            }),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}
