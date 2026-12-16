import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum/platform_file_actions.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum_core/table.dart';

import '../rich_editor.dart';
import '../widgets/app_icons.dart';
import 'csv_table_source.dart';
import 'note_table_source.dart';
import 'database_controller.dart';
import 'database_screen.dart';
import 'sidecar_view.dart';

final _rowCounts = <(Object, String, int), int?>{};

String csvChipLabel(String fileName, int? rows) {
  return rows == null
      ? fileName
      : '$fileName · $rows ${rows == 1 ? 'row' : 'rows'}';
}

Future<int?> csvRowCount(VaultStorage storage, String path) async {
  try {
    final size = (await storage.stat(path))?.size;
    if (size != null) {
      final key = (storage.syncIdentity, path, size);
      if (_rowCounts.containsKey(key)) return _rowCounts[key];
      final count = CsvDocument.parse(
        utf8.decode(await storage.readBytes(path)),
      ).rows.length;
      return _rowCounts[key] = count;
    }
    final bytes = await storage.readBytes(path);
    final key = (storage.syncIdentity, path, bytes.length);
    if (_rowCounts.containsKey(key)) return _rowCounts[key];
    return _rowCounts[key] = CsvDocument.parse(utf8.decode(bytes)).rows.length;
  } catch (_) {
    return null;
  }
}

bool get isDesktopPlatform =>
    Platform.isMacOS || Platform.isWindows || Platform.isLinux;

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

Future<bool> openNoteTable(
  BuildContext context,
  AnthorumEditingController controller,
  String protectedId,
  String notePath, {
  bool? desktop,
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
      // A sidecar that cannot be written must not surface as an unhandled error.
      unawaited(_source.saveSettings(next).catchError((Object _) {}));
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
          onOpenUrl: openExternalUrl,
          onCopySaved: widget.storage == null ? null : _copySaved,
          leading: const BackButton(),
        ),
      ),
    );
  }
}
