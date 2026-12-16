import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show findDuplicates, NoteRef, VaultIndex, VaultStorage;
import '../../workspace_controller.dart';
import '../../surfaces.dart';
import '../app_icons.dart';
import '../ds/app_section.dart';
import '../ds/app_tile.dart';
import '../settings_sheet.dart';
import 'settings_page.dart';
import '../constants.dart';
import '../snack.dart';
import '../ds/app_empty_state.dart';
import '../dialogs.dart';
import '../loading.dart';

class MaintenancePage extends StatelessWidget {
  const MaintenancePage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  Widget build(BuildContext context) {
    // Count the same list the Problems screen shows: the validation report
    // when there is one (Maintenance said 4 while Problems listed 229, AU.5).
    final workspace = settings.workspace;
    final problems =
        (workspace?.validation?.problems ?? workspace?.index?.problems)
            ?.where((p) => !p.code.startsWith('sync-'))
            .length;
    return SettingsPage(
      title: 'Maintenance',
      children: [
        AppTile(
          icon: AppIcons.warning,
          title: 'Problems',
          // A count draws the eye when something is wrong (#45).
          count: problems == null || problems == 0 ? null : problems,
          onTap: settings.onProblems,
        ),
        if (settings.storage != null)
          _LatestHealthReportTile(
            storage: settings.storage!,
            onOpenPath: settings.onOpenPath,
          ),
        AppTile(
          icon: Icons.content_copy,
          title: 'Duplicates',
          onTap: settings.workspace == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        _DuplicatesPage(workspace: settings.workspace!),
                  ),
                ),
        ),
        // Bringing notes in (persona audit F-014: grouped by what they do).
        AppSection(
          title: 'Import',
          children: [
            AppTile(
              icon: Icons.drive_folder_upload_outlined,
              title: 'Import vault',
              subtitle: 'Convert a whole vault folder into Anthorum notes',
              onTap: () => unawaited(settings.onImportVault()),
            ),
            AppTile(
              icon: Icons.extension_outlined,
              title: 'Modules',
              subtitle: 'Manage courses or install a .tylogpack',
              onTap: () => unawaited(settings.onInstallModule()),
            ),
            AppTile(
              icon: Icons.cleaning_services_outlined,
              title: 'Clean up imported notes',
              subtitle: 'Remove empty Logseq drawers and trailing blanks',
              onTap: () => unawaited(settings.onStripImportNoise()),
            ),
          ],
        ),
        // Repairs most people never need; each says when to use it.
        AppSection(
          title: 'Advanced',
          children: [
            AppTile(
              icon: Icons.refresh,
              title: 'Rebuild index',
              subtitle: 'Read every note again when search misses one',
              onTap: settings.onRebuildIndex,
            ),
            AppTile(
              icon: Icons.auto_fix_high,
              title: 'Relink vault',
              subtitle: 'Repair links after files were moved',
              onTap: settings.onRelinkVault,
            ),
            AppTile(
              icon: Icons.build_outlined,
              title: 'Migrate entity types',
              subtitle: 'Update older notes to the current format',
              onTap: () => unawaited(settings.onMigrateEntityTypes()),
            ),
            AppTile(
              icon: Icons.account_tree_outlined,
              title: 'Migrate namespace titles',
              subtitle: 'Turn "a/b" titles into parts of a page',
              onTap: settings.onMigrateNamespaces == null
                  ? null
                  : () => unawaited(settings.onMigrateNamespaces!()),
            ),
            // Semantic search needs AI helpers (persona audit F-010).
            if (workspace?.shows(Surface.settingsAi) ?? true)
              AppTile(
                icon: Icons.manage_search,
                title: 'Semantic search',
                subtitle: 'Find notes by meaning',
                onTap: settings.onSemanticSearch,
              ),
          ],
        ),
      ],
    );
  }
}

class _LatestHealthReportTile extends StatefulWidget {
  const _LatestHealthReportTile({required this.storage, this.onOpenPath});
  final VaultStorage storage;
  final ValueChanged<String>? onOpenPath;

  @override
  State<_LatestHealthReportTile> createState() =>
      _LatestHealthReportTileState();
}

class _LatestHealthReportTileState extends State<_LatestHealthReportTile> {
  late final Future<String?> _report = _latestHealthReport(widget.storage);

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _report,
    builder: (context, snapshot) {
      final path = snapshot.data;
      if (path == null) return const SizedBox.shrink();
      return AppTile(
        icon: Icons.health_and_safety_outlined,
        title: 'Latest health report',
        subtitle: path.split('/').last.split('.').first,
        // The report is JSON that can list thousands of findings: opening it
        // in the editor froze the app for 35-80 s and showed raw JSON behind
        // Settings (AU.2). It opens as a readable page inside Settings.
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '$kSettingsRoute/health'),
            builder: (_) => HealthReportPage(
              storage: widget.storage,
              path: path,
              onOpenPath: widget.onOpenPath,
            ),
          ),
        ),
      );
    },
  );
}

Future<String?> _latestHealthReport(VaultStorage storage) async {
  const root = '_system/health';
  if (!await storage.exists(root)) return null;
  final reports =
      (await storage.list(path: root))
          .where(
            (entry) =>
                !entry.isDirectory &&
                RegExp(
                  r'^_system/health/\d{4}-\d{2}-\d{2}\.json$',
                ).hasMatch(entry.path),
          )
          .map((entry) => entry.path)
          .toList()
        ..sort();
  return reports.isEmpty ? null : reports.last;
}

/// One finding of a health report (`_system/health/<date>.json`).
@visibleForTesting
typedef HealthIssue = ({String code, String path, int? line, String? message});

/// The parsed parts of a health report the page shows.
@visibleForTesting
typedef HealthReportSummary = ({
  String date,
  int? scanned,
  int? typstChecked,
  Map<String, List<HealthIssue>> byCode,
});

/// Parses a health report; tolerant of missing or odd fields.
@visibleForTesting
HealthReportSummary parseHealthReport(String text) {
  final data = jsonDecode(text);
  final map = data is Map ? data : const {};
  final byCode = <String, List<HealthIssue>>{};
  for (final issue
      in map['issues'] is List ? map['issues'] as List : const []) {
    if (issue is! Map) continue;
    final code = issue['code'];
    final path = issue['path'];
    if (code is! String || path is! String) continue;
    byCode.putIfAbsent(code, () => []).add((
      code: code,
      path: path,
      line: issue['line'] is int ? issue['line'] as int : null,
      message: issue['message'] is String ? issue['message'] as String : null,
    ));
  }
  final typst = map['typstCompile'];
  return (
    date: map['date'] is String ? map['date'] as String : '',
    scanned: map['scanned'] is int ? map['scanned'] as int : null,
    typstChecked: typst is Map && typst['checked'] is int
        ? typst['checked'] as int
        : null,
    byCode: Map.fromEntries(
      byCode.entries.toList()
        ..sort((a, b) => b.value.length.compareTo(a.value.length)),
    ),
  );
}

/// A health report as a readable list: findings grouped by kind, each
/// group collapsed, each row opens its note.
class HealthReportPage extends StatefulWidget {
  const HealthReportPage({
    super.key,
    required this.storage,
    required this.path,
    this.onOpenPath,
  });
  final VaultStorage storage;
  final String path;
  final ValueChanged<String>? onOpenPath;

  @override
  State<HealthReportPage> createState() => _HealthReportPageState();
}

class _HealthReportPageState extends State<HealthReportPage> {
  late final Future<HealthReportSummary> _summary = widget.storage
      .readText(widget.path)
      // Large reports parse off the UI thread so the page never freezes.
      .then(
        (text) => text.length < 100000
            ? parseHealthReport(text)
            : compute(parseHealthReport, text),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        'Health report ${widget.path.split('/').last.split('.').first}',
      ),
    ),
    body: FutureBuilder<HealthReportSummary>(
      future: _summary,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return AppEmptyState.error(
            title: 'Could not read the report',
            hint: 'The file may be damaged. Run the vault health check again.',
            details: '${snapshot.error}',
          );
        }
        final report = snapshot.data;
        if (report == null) {
          return const AppEmptyState(
            icon: Icons.health_and_safety_outlined,
            title: 'Reading report…',
            hint: '',
            loading: true,
          );
        }
        final total = report.byCode.values.fold<int>(
          0,
          (sum, list) => sum + list.length,
        );
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: kSpace8),
          children: [
            ListTile(
              title: Text(
                total == 0
                    ? 'No findings'
                    : '$total finding${total == 1 ? '' : 's'}',
              ),
              subtitle: Text(
                [
                  if (report.scanned != null) '${report.scanned} notes scanned',
                  if (report.typstChecked != null)
                    '${report.typstChecked} compiled with Typst',
                ].join(' · '),
              ),
            ),
            for (final entry in report.byCode.entries)
              ExpansionTile(
                title: Text(entry.key),
                trailing: Text('${entry.value.length}'),
                children: [
                  for (final issue in entry.value.take(_maxRowsPerKind))
                    ListTile(
                      dense: true,
                      title: Text(issue.path),
                      subtitle: issue.message == null && issue.line == null
                          ? null
                          : Text(
                              [
                                if (issue.line != null) 'line ${issue.line}',
                                ?issue.message,
                              ].join(': '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: widget.onOpenPath == null
                          ? null
                          : () => widget.onOpenPath!(issue.path),
                    ),
                  if (entry.value.length > _maxRowsPerKind)
                    ListTile(
                      dense: true,
                      title: Text(
                        '${entry.value.length - _maxRowsPerKind} more not shown',
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    ),
  );
}

const _maxRowsPerKind = 200;

class _DuplicatesPage extends StatefulWidget {
  const _DuplicatesPage({required this.workspace});
  final WorkspaceController workspace;

  @override
  State<_DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<_DuplicatesPage> {
  Future<void> merge(List<NoteRef> group, NoteRef loser) async {
    final survivor = await showDialog<NoteRef>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose a page to keep'),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace24,
              vertical: kSpace8,
            ),
            child: Text('Page to remove: ${loser.title} · ${loser.path}'),
          ),
          for (final n in group.where((n) => n.path != loser.path))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, n),
              child: Text('${n.title} · ${n.path}'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (survivor == null || !mounted) return;
    try {
      final preview = await widget.workspace.previewDuplicateMerge(
        survivor.path,
        loser.path,
      );
      if (!mounted) return;
      final confirmed = await showConfirmDialog(
        context,
        title: 'Preview merge',
        contentBuilder: (context) => SingleChildScrollView(
          child: Text(
            'Keep: ${survivor.path}\nRemove: ${loser.path}\n\nOnly indexed #tylog.ref-note links are updated. Check other link forms before merging.\n\nFiles to change:\n${preview.files.join('\n')}',
          ),
        ),
        confirmLabel: 'Merge',
        destructive: true,
      );
      if (confirmed != true) return;
      await widget.workspace.mergeDuplicate(preview);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        showSnack(context, 'Merge could not finish: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.workspace,
    builder: (context, _) {
      final index = widget.workspace.index;
      final failed = widget.workspace.status.startsWith(
        'Index refresh failed:',
      );
      return Scaffold(
        appBar: AppBar(title: const Text('Duplicates')),
        body: index == null
            ? Center(
                child: failed
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Index could not be loaded'),
                          const SizedBox(height: kSpace8),
                          TextButton(
                            onPressed: () => widget.workspace.rebuildIndex(),
                            child: const Text('Retry'),
                          ),
                        ],
                      )
                    : widget.workspace.awaitingIndex
                    ? const LoadingIndicator()
                    : const Text('No index available'),
              )
            : _duplicateList(index),
      );
    },
  );

  Widget _duplicateList(VaultIndex index) {
    final groups = findDuplicates(index);
    if (groups.isEmpty) {
      return const AppEmptyState(
        icon: Icons.check_circle_outline,
        title: 'No duplicates found',
        hint: 'Every note in this vault has its own title.',
      );
    }
    return ListView.builder(
      itemCount: groups.length,
      itemBuilder: (context, i) => Card(
        child: Column(
          children: [
            for (final note in groups[i])
              ListTile(
                title: Text(
                  note.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: TextButton(
                  onPressed: () => merge(groups[i], note),
                  child: const Text('Merge into…'),
                ),
                subtitle: Text(
                  '${note.path} · ${(index.backlinksByTarget[note.path] ?? const []).length} backlinks',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
