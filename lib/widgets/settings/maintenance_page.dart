import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show healRunLine, problemTitle, VaultStorage;
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../settings_sheet.dart';
import 'settings_page.dart';
import 'package:anthorum_ui/ds/constants.dart';
import '../disk_space_page.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';

// Frame: settings_maintenance
class MaintenancePage extends StatelessWidget {
  const MaintenancePage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  Widget build(BuildContext context) {
    return SettingsPage(
      title: 'Maintenance',
      children: [
        // Bringing notes in (persona audit F-014: grouped by what they do).
        AppSection(
          title: 'Import',
          divider: false,
          children: [
            AppTile(
              icon: Icons.drive_folder_upload_outlined,
              title: Surface.maintenanceImport.label,
              subtitle: 'Convert a whole vault folder into Anthorum pages',
              onTap: () => unawaited(settings.onImportVault()),
            ),
          ],
        ),
        // Tools most people never need: only with Developer on (FZ.6).
        if (settings.workspace?.shows(Surface.maintenanceIndex) ?? false)
          AppSection(
            title: 'Developer',
            children: [
              if (settings.storage != null)
                _LatestHealthReportTile(
                  storage: settings.storage!,
                  onOpenPath: settings.onOpenPath,
                ),
              AppTile(
                icon: Icons.donut_large_outlined,
                title: Surface.maintenanceDisk.label,
                subtitle:
                    'What fills a folder, with trash and caches highlighted',
                onTap: settings.storage == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          settings: const RouteSettings(
                            name: '$kSettingsRoute/disk',
                          ),
                          builder: (_) =>
                              DiskSpacePage(storage: settings.storage!),
                        ),
                      ),
              ),
              AppTile(
                icon: Icons.refresh,
                title: Surface.maintenanceIndex.label,
                subtitle: 'Read every page again when search misses one',
                onTap: settings.onRebuildIndex,
              ),
              AppTile(
                icon: Icons.auto_fix_high,
                title: Surface.maintenanceRelink.label,
                subtitle: 'Repair links after files were moved',
                onTap: settings.onRelinkVault,
              ),
              AppTile(
                icon: Icons.build_outlined,
                title: Surface.maintenanceKinds.label,
                subtitle: 'Update older pages to the current format',
                onTap: () => unawaited(settings.onMigrateEntityTypes()),
              ),
              AppTile(
                icon: Icons.account_tree_outlined,
                title: Surface.maintenanceTitles.label,
                subtitle: '"A/B" becomes page B, a part of page A',
                onTap: settings.onMigrateNamespaces == null
                    ? null
                    : () => unawaited(settings.onMigrateNamespaces!()),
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
        title: Surface.maintenanceHealth.label,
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

// Surface: maintenanceHealth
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
  // Read now, not from the report: the report can be a day old.
  late final Future<String?> _repair = healRunLine(widget.storage);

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
            FutureBuilder<String?>(
              future: _repair,
              builder: (context, repair) => repair.data == null
                  ? const SizedBox.shrink()
                  : ListTile(
                      leading: const Icon(Icons.healing),
                      title: Text(repair.data!),
                    ),
            ),
            ListTile(
              title: Text(
                total == 0
                    ? 'No findings'
                    : '$total finding${total == 1 ? '' : 's'}',
              ),
              subtitle: Text(
                [
                  if (report.scanned != null) '${report.scanned} pages scanned',
                  if (report.typstChecked != null)
                    '${report.typstChecked} compiled with Typst',
                ].join(' · '),
              ),
            ),
            for (final entry in report.byCode.entries)
              ExpansionTile(
                title: Text(problemTitle(entry.key)),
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
