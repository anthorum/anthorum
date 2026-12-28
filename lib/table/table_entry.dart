import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/platform_file_actions.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_core/table.dart';

import '../workspace_controller.dart';
import '../rich_editor.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:anthorum_ui/ds/snack.dart';
import 'csv_table_source.dart';
import 'note_table_source.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'sidecar_view.dart';
import 'package:anthorum_ui/desktop.dart';

final _rowCounts = <(Object, String), (int?, DateTime?, int)>{};

String csvChipLabel(String fileName, int? rows) {
  return rows == null
      ? fileName
      : '$fileName · $rows ${rows == 1 ? 'row' : 'rows'}';
}

/// The rows of the CSV at [path], counted again when its size or time changed;
/// null when it cannot be read.
Future<int?> csvRowCount(VaultStorage storage, String path) async {
  try {
    final stat = await storage.stat(path);
    final key = (storage.syncIdentity, path);
    if (_rowCounts[key] case (
      final size?,
      final modified,
      final rows,
    ) when size == stat?.size && modified == stat?.modified) {
      return rows;
    }
    final bytes = await storage.readBytes(path);
    final rows = bytes.length < 200000
        ? _countRows(bytes)
        : await compute(_countRows, bytes);
    _rowCounts[key] = (stat?.size, stat?.modified, rows);
    return rows;
  } catch (error, stack) {
    unawaited(AppLog.instance?.record('count the rows', error, stack));
    return null;
  }
}

int _countRows(List<int> bytes) =>
    CsvDocument.parse(utf8.decode(bytes)).rows.length;

Future<bool> openTableForAttachment(
  BuildContext context,
  VaultStorage storage,
  String path, {
  VoidCallback? onClosed,
  bool? desktop,
}) async {
  if (!path.toLowerCase().endsWith('.csv')) return false;
  unawaited(
    Navigator.of(context)
        .push<void>(
          MaterialPageRoute(
            builder: (_) => TableHost(
              source: CsvTableSource(storage: storage, path: path),
              desktop: desktop ?? isDesktopPlatform,
              storage: storage,
            ),
          ),
        )
        .then((_) => onClosed?.call()),
  );
  return true;
}

/// Writes the open page now; when that fails, its text is also kept in the
/// app's own folder.
@visibleForTesting
Future<bool> writeOpenPage(WorkspaceController workspace) async {
  await workspace.save();
  if (!workspace.dirty || !workspace.status.startsWith('Save failed')) {
    return true;
  }
  workspace.keepUnsaved();
  return false;
}

/// [openNoteTable] for the page open in [workspace].
Future<bool> openPageTable(
  BuildContext context,
  AnthorumEditingController controller,
  String protectedId,
  WorkspaceController workspace,
) async {
  final path = workspace.note;
  return path != null &&
      await openNoteTable(
        context,
        controller,
        protectedId,
        path,
        writePage: () => writeOpenPage(workspace),
      );
}

Future<bool> openNoteTable(
  BuildContext context,
  AnthorumEditingController controller,
  String protectedId,
  String notePath, {
  bool? desktop,
  Future<bool> Function()? writePage,
}) async {
  if (loadTypstTable(controller.protectedSource(protectedId)).model == null) {
    return false;
  }
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => TableHost(
        source: NoteTableSource(
          controller: controller,
          blockId: protectedId,
          notePath: notePath,
          writePage: writePage,
        ),
        desktop: desktop ?? isDesktopPlatform,
      ),
    ),
  );
  return true;
}

/// Owns the controller of a file table and keeps the version 1 sidecar in step
/// with the view. [storage] is set for a CSV, the only table saved as a copy.
@visibleForTesting
// Surface: tables
// No frame: controller host around DatabaseScreen, draws nothing of its own
class TableHost extends StatefulWidget {
  const TableHost({required this.source, required this.desktop, this.storage});

  final TableSource source;
  final bool desktop;
  final VaultStorage? storage;

  @override
  State<TableHost> createState() => _TableHostState();
}

class _TableHostState extends State<TableHost> {
  late DatabaseController _controller;
  late TableSource _source;

  @override
  void initState() {
    super.initState();
    _source = widget.source;
    _controller = DatabaseController(_source);
    _open(_controller, _source);
  }

  Future<void> _open(DatabaseController controller, TableSource source) async {
    await controller.load();
    if (!mounted || controller != _controller) return;
    controller.setView(viewFromSettings(source.settings));
    setState(() {});
  }

  // The sidecar is written only when a version 1 setting really changed.
  void _viewChanged(DatabaseView view) {
    final next = settingsWithView(_source.settings, view);
    if (jsonEncode(next.toJson()) != jsonEncode(_source.settings.toJson())) {
      unawaited(_saveView(next));
    }
  }

  Future<void> _saveView(TableSettings next) async {
    try {
      await _source.saveSettings(next);
    } on UnreadableSettings catch (error) {
      if (mounted) showSettingsError(context, 'View not saved', error);
    } catch (error, stack) {
      if (!mounted) return;
      showError(
        ScaffoldMessenger.of(context),
        'save the view',
        error,
        stack: stack,
      );
    }
  }

  void _copySaved(String path) {
    final old = _controller;
    final source = CsvTableSource(storage: widget.storage!, path: path);
    setState(() {
      _source = source;
      _controller = DatabaseController(source);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    _open(_controller, source);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _controller.data;
    return Scaffold(
      body: SafeArea(
        child: DatabaseScreen(
          key: ValueKey(_controller),
          controller: _controller,
          title: data?.title ?? '',
          icon: AppIcons.table,
          initialLayout: ViewLayout.table,
          onViewChanged: _viewChanged,
          onOpenUrl: (url) => openExternalUrl(context, url),
          onCopySaved: widget.storage == null ? null : _copySaved,
          leading: const BackButton(),
        ),
      ),
    );
  }
}
