import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        RegistryEntry,
        extensionMarketPath,
        extensionMarketRepo,
        extensionRegistryPath,
        listInstalledModules,
        mergeRegistries,
        parseExtensionRegistry,
        searchExtensionRegistry,
        uninstallModule,
        withAllBuiltins;

import '../../workspace_controller.dart';
import '../../play_build.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/app_search_field.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../settings_sheet.dart' show kSettingsRoute;
import 'package:anthorum_ui/ds/snack.dart';
import 'settings_page.dart';

/// Icons for first-party extensions; a pack shows the extension glyph.
const extensionIcons = <String, IconData>{
  'olt': AppIcons.lab,
  'scan': AppIcons.scan,
  'news': AppIcons.newsDesk,
  'family': AppIcons.family,
  'research': AppIcons.research,
  'flashcards': AppIcons.flashcards,
  'web': AppIcons.web,
  'books': AppIcons.books,
  'highlights': AppIcons.highlights,
  'ai': AppIcons.aiHelpers,
  'dev': AppIcons.developer,
};

IconData _iconOf(RegistryEntry entry) =>
    extensionIcons[entry.id] ?? Icons.extension_outlined;

/// The built-in extensions the app ships with, then the same with the market's
/// packs and vaults added (RC.25). A failed fetch (offline, rate-limited) ends
/// the stream with an error after the shipped list, and the page says so.
Stream<List<RegistryEntry>> loadExtensionRegistry(
  WorkspaceController? workspace,
) async* {
  var shipped = withAllBuiltins(const []);
  try {
    shipped = withAllBuiltins(
      parseExtensionRegistry(
        await rootBundle.loadString(extensionRegistryPath),
      ),
    );
  } catch (_) {
    // The names and summaries in the code are enough.
  }
  shipped = [
    for (final entry in shipped)
      if (!entry.isBuiltin || extensionOffered(entry.id)) entry,
  ];
  yield shipped;
  if (workspace == null) return;
  final client = await workspace.githubClient();
  final file = await client.getContent(
    extensionMarketRepo,
    extensionMarketPath,
    'main',
  );
  yield mergeRegistries(
    shipped,
    parseExtensionRegistry(utf8.decode(file.bytes)),
  );
}

/// Categories in the order they are listed: where to start, then what anyone
/// may want, then what is for a lab, a news desk or a developer.
List<String> browseCategories(Iterable<RegistryEntry> entries) {
  const last = {'Lab', 'News', 'Developer'};
  final all = {for (final e in entries) e.category};
  return [
    ...all.where((c) => c == 'Start here'),
    ...all.where((c) => c != 'Start here' && !last.contains(c)),
    ...all.where(last.contains),
  ];
}

// Frame: extensions_browse
/// Settings > Extensions > Browse: every extension on offer, by category,
/// with a search field. A tap opens its detail page.
class ExtensionsBrowsePage extends StatefulWidget {
  const ExtensionsBrowsePage({
    super.key,
    required this.workspace,
    this.registry,
    this.onInstallPack,
  });

  final WorkspaceController? workspace;

  /// The entries to list; defaults to [loadExtensionRegistry].
  final Stream<List<RegistryEntry>>? registry;

  /// Downloads a listed pack and installs it, or opens a listed vault.
  final Future<void> Function(RegistryEntry entry)? onInstallPack;

  @override
  State<ExtensionsBrowsePage> createState() => _ExtensionsBrowsePageState();
}

class _ExtensionsBrowsePageState extends State<ExtensionsBrowsePage> {
  List<RegistryEntry> _entries = const [];
  Set<String> _packs = const {};
  String _query = '';

  /// The market's own list did not come: only what ships with the app shows.
  bool _marketMissing = false;
  StreamSubscription<List<RegistryEntry>>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = (widget.registry ?? loadExtensionRegistry(widget.workspace))
        .listen(
          (entries) {
            if (mounted) setState(() => _entries = entries);
          },
          onError: (Object _) {
            if (mounted) setState(() => _marketMissing = true);
          },
        );
    unawaited(_loadPacks());
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _loadPacks() async {
    final storage = widget.workspace?.vault?.storage;
    if (storage == null) return;
    final modules = await listInstalledModules(storage);
    if (mounted) setState(() => _packs = {for (final m in modules) m.id});
  }

  bool _installed(RegistryEntry entry, Set<String> enabled) =>
      entry.isBuiltin ? enabled.contains(entry.id) : _packs.contains(entry.id);

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    return ListenableBuilder(
      listenable: Listenable.merge([?workspace?.enabledExtensions]),
      builder: (context, _) {
        final enabled = workspace?.enabledExtensions.value ?? const {};
        final shown = searchExtensionRegistry(_entries, _query);
        final categories = browseCategories(shown);
        return SettingsPage(
          title: 'Browse extensions',
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace16,
                vertical: kSpace8,
              ),
              child: AppSearchField(
                hintText: 'Search extensions',
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            if (_marketMissing)
              const AppTile(
                icon: AppIcons.warning,
                title: 'The market can\'t be reached',
                subtitle: 'Check the connection and open this page again.',
              ),
            if (shown.isEmpty && _query.trim().isNotEmpty)
              const AppTile(icon: Icons.search_off, title: 'No matches'),
            for (final (index, category) in categories.indexed)
              AppSection(
                title: category,
                divider: index > 0,
                children: [
                  for (final entry in shown.where(
                    (e) => e.category == category,
                  ))
                    AppTile(
                      key: ValueKey('browse-${entry.id}'),
                      icon: _iconOf(entry),
                      title: entry.name,
                      subtitle: entry.summary,
                      trailing: _installed(entry, enabled)
                          ? Text(
                              'Installed',
                              style: Theme.of(context).textTheme.labelMedium,
                            )
                          : null,
                      chevron: !_installed(entry, enabled),
                      onTap: () => _open(entry),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  Future<void> _open(RegistryEntry entry) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        // The name lets "Open" and "Install" close all of Settings.
        settings: const RouteSettings(name: '$kSettingsRoute/extension'),
        builder: (_) => ExtensionDetailPage(
          entry: entry,
          workspace: widget.workspace,
          packInstalled: _packs.contains(entry.id),
          onInstallPack: widget.onInstallPack,
        ),
      ),
    );
    await _loadPacks();
  }
}

// Surface: settingsExtensions
// Frame: extension_detail
/// One extension: what it adds, where it shows up, what it may touch, and
/// Install or Remove. A built-in installs by switching on; a pack downloads
/// from its GitHub release.
class ExtensionDetailPage extends StatefulWidget {
  const ExtensionDetailPage({
    super.key,
    required this.entry,
    required this.workspace,
    this.packInstalled = false,
    this.onInstallPack,
  });

  final RegistryEntry entry;
  final WorkspaceController? workspace;
  final bool packInstalled;
  final Future<void> Function(RegistryEntry entry)? onInstallPack;

  @override
  State<ExtensionDetailPage> createState() => _ExtensionDetailPageState();
}

class _ExtensionDetailPageState extends State<ExtensionDetailPage> {
  late bool _packInstalled = widget.packInstalled;
  bool _busy = false;
  late ScaffoldMessengerState _messenger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  /// The Undo of a message can come after the page is left.
  Future<void> _run(Future<void> Function() action) async {
    final messenger = _messenger;
    if (mounted) setState(() => _busy = true);
    try {
      await action();
    } catch (error, stack) {
      if (mounted) {
        showSettingsError(context, 'Not changed', error);
      } else {
        showError(messenger, 'change the extension', error, stack: stack);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() => _run(() async {
    final entry = widget.entry;
    if (entry.isBuiltin) {
      await widget.workspace!.setExtensionEnabled(entry.id, true);
    } else {
      await widget.onInstallPack!(entry);
    }
  });

  Future<void> _remove() => _run(() async {
    final entry = widget.entry;
    if (entry.isBuiltin) {
      // Switching a built-in off keeps its files: offer Undo, don't ask.
      final workspace = widget.workspace!;
      await workspace.setExtensionEnabled(entry.id, false);
      if (mounted) {
        showUndoSnack(
          context,
          'Switched off ${entry.name}',
          () => unawaited(
            _run(() => workspace.setExtensionEnabled(entry.id, true)),
          ),
        );
      }
      return;
    }
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove ${entry.name}?',
      message: 'Only unedited files are removed. Edited files are kept.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed) return;
    await uninstallModule(widget.workspace!.vault!.storage, entry.id);
    if (mounted) setState(() => _packInstalled = false);
  });

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final workspace = widget.workspace;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([?workspace?.enabledExtensions]),
      builder: (context, _) {
        final installed = entry.isBuiltin
            ? workspace?.enabledExtensions.value.contains(entry.id) ?? false
            : _packInstalled;
        final canAct =
            !_busy &&
            workspace?.vault != null &&
            (entry.isBuiltin || installed || widget.onInstallPack != null);
        return SettingsPage(
          title: entry.name,
          children: [
            AppTile(
              icon: _iconOf(entry),
              title: entry.name,
              subtitle: [
                if (entry.author.isNotEmpty) entry.author,
                entry.isBuiltin ? 'Built in' : entry.repo!,
                ?entry.version,
              ].join(' · '),
              flat: true,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                kSpace16,
                kSpace8,
                kSpace16,
                kSpace8,
              ),
              child: Text(entry.summary, style: theme.textTheme.bodyLarge),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace16,
                vertical: kSpace8,
              ),
              child: installed
                  ? OutlinedButton(
                      key: const ValueKey('extension-remove'),
                      onPressed: canAct ? _remove : null,
                      child: Text(entry.isBuiltin ? 'Switch off' : 'Remove'),
                    )
                  : FilledButton(
                      key: const ValueKey('extension-install'),
                      onPressed: canAct ? _install : null,
                      child: Text(entry.isVault ? 'Open' : 'Install'),
                    ),
            ),
            if (entry.adds.isNotEmpty)
              AppSection(
                title: 'Adds',
                children: [
                  for (final line in entry.adds)
                    AppTile(
                      icon: Icons.add_circle_outline,
                      title: line,
                      flat: true,
                    ),
                ],
              ),
            if (entry.permissions.isNotEmpty)
              AppSection(
                title: 'Can',
                children: [
                  for (final line in entry.permissions)
                    AppTile(
                      icon: Icons.lock_open_outlined,
                      title: line,
                      flat: true,
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}
