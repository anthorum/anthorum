import 'package:anthorum_core/safe_file_name.dart' show windowsNameProblem;
import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../../nextcloud_sync/conflict_choice.dart' show conflictPageName;
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/ds/app_tile.dart';

/// A file changed here that a paired device has not taken yet.
class SyncWaitingFile {
  const SyncWaitingFile({
    required this.vaultId,
    required this.nodeId,
    required this.path,
  });

  final String vaultId;
  final String nodeId;
  final String path;
}

const _path = TableColumn(
  'path',
  ColumnType.text,
  label: 'File',
  readOnly: true,
);

TableColumn _select(String name, String label, Iterable<String> options) =>
    TableColumn(
      name,
      ColumnType.select,
      label: label,
      readOnly: true,
      options: {...options}.toList()..sort(),
    );

// Surface: settingsSync
// Frame: sync_waiting_page
/// The files waiting for a device, as this device knows them.
class SyncWaitingPage extends StatelessWidget {
  const SyncWaitingPage({
    super.key,
    required this.files,
    required this.deviceNames,
    required this.vaultNames,
  });

  final List<SyncWaitingFile> files;

  /// By node id.
  final Map<String, String> deviceNames;

  /// By vault id.
  final Map<String, String> vaultNames;

  String _device(SyncWaitingFile file) =>
      deviceNames[file.nodeId] ?? 'Unknown device';

  String _vault(SyncWaitingFile file) =>
      vaultNames[file.vaultId] ?? 'Unknown vault';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Waiting')),
    body: ContentList<SyncWaitingFile>(
      name: 'sync-waiting',
      title: 'Waiting',
      icon: Icons.schedule,
      items: files,
      fields: [
        ContentField(_path, (file) => conflictPageName(file.path)),
        ContentField(_select('device', 'Device', files.map(_device)), _device),
        ContentField(_select('vault', 'Vault', files.map(_vault)), _vault),
      ],
      pathOf: (file) => '${file.vaultId}/${file.nodeId}/${file.path}',
      onOpen: (_) {},
      cardOf: (context, file) => AppTile(
        icon: Icons.schedule,
        title: conflictPageName(file.path),
        subtitle: 'Waiting for ${_device(file)} · ${_vault(file)}',
      ),
      emptyTitle: 'Nothing waiting',
      emptyHint: 'No change on this device waits to be sent.',
    ),
  );
}

// Surface: settingsSync
// Frame: sync_skipped_page
/// The files sync leaves out because this device cannot keep their names.
class SyncSkippedPage extends StatelessWidget {
  const SyncSkippedPage({super.key, required this.paths});

  final List<String> paths;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Skipped files')),
    body: ContentList<String>(
      name: 'sync-skipped',
      title: 'Skipped files',
      icon: Icons.drive_file_rename_outline,
      items: paths,
      fields: [ContentField(_path, (path) => path)],
      pathOf: (path) => path,
      onOpen: (_) {},
      cardOf: (context, path) => AppTile(
        icon: Icons.drive_file_rename_outline,
        title: path,
        subtitle: windowsNameProblem(path),
      ),
      emptyTitle: 'No skipped files',
      emptyHint: 'Every name can be kept here.',
    ),
  );
}
