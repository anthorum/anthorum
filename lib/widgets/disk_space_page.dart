// Surface: maintenanceDisk
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart'
    show
        CompositeVaultStorage,
        DiskScan,
        LocalVaultStorage,
        SizeNode,
        SizeTree,
        VaultStorage,
        buildDiskTree,
        diskFree,
        listerOf,
        scanDiskSpace,
        sizeInWords;
import 'package:anthorum_ui/ds/snack.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../platform_file_actions.dart';
import 'package:anthorum_ui/vault_storage.dart' show AndroidTreeVaultStorage;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/widgets/size_tree_view.dart';
import 'package:anthorum_ui/desktop.dart';

/// What the page shows: the scan and the free space of its disk.
typedef DiskReport = ({DiskScan scan, ({int free, int total})? disk});

/// Measures the folder [path], or the open vault when it is null.
/// [onProgress] gets the number of files counted so far; [stop] completes
/// when nobody waits for the answer any more.
typedef DiskReader =
    Future<DiskReport> Function(
      String? path,
      void Function(int files) onProgress,
      Future<void> stop,
    );

/// The disk that holds a folder Android shares with the app, from the folder's
/// address: `primary:Documents/Vault` is on the phone, `1A2B-3C4D:Vault` on a
/// card. Null for a folder of another app (a cloud).
@visibleForTesting
String? diskOfTree(String uri) {
  final address = Uri.tryParse(uri);
  if (address?.host != 'com.android.externalstorage.documents') return null;
  final parts = address!.pathSegments;
  final at = parts.indexOf('tree') + 1;
  if (at == 0 || at == parts.length || !parts[at].contains(':')) return null;
  final volume = parts[at].split(':').first;
  return volume == 'primary' || volume == 'home'
      ? '/storage/emulated/0'
      : '/storage/$volume';
}

// Frame: disk_space
/// Settings > Maintenance > Disk space: what fills the vault, the app's own
/// folder or, on a computer, any folder. It shows and highlights; it never
/// deletes.
class DiskSpacePage extends StatefulWidget {
  const DiskSpacePage({
    super.key,
    required this.storage,
    this.read,
    this.canPick,
  });

  final VaultStorage storage;

  /// Tests give their own answer instead of reading a disk.
  final DiskReader? read;

  /// Whether any folder can be chosen; by default on a computer only, since a
  /// phone does not let an app read other folders.
  final bool? canPick;

  @override
  State<DiskSpacePage> createState() => _DiskSpacePageState();
}

class _DiskSpacePageState extends State<DiskSpacePage> {
  DiskReport? _report;
  Object? _error;
  int _files = 0;

  /// The folder shown; null is the open vault.
  String? _path;
  Completer<void>? _stop;

  /// The vault's own folder: the app hands over a storage that also shows
  /// connected sources, which are not files of the vault.
  VaultStorage get _storage => switch (widget.storage) {
    CompositeVaultStorage(:final main) => main,
    final storage => storage,
  };

  @override
  void initState() {
    super.initState();
    unawaited(_scan(null));
  }

  @override
  void dispose() {
    _stop?.complete();
    super.dispose();
  }

  /// What Try again does: the look that failed.
  late Future<void> Function() _retry;

  Future<void> _scan(String? path) async {
    _retry = () => _scan(path);
    _stop?.complete();
    final stop = _stop = Completer<void>();
    setState(() {
      _path = path;
      _report = _error = null;
      _files = 0;
    });
    bool current() => mounted && identical(_stop, stop);
    try {
      final report = await (widget.read ?? _read)(path, (files) {
        if (current()) setState(() => _files = files);
      }, stop.future);
      if (current()) setState(() => _report = report);
    } catch (error) {
      if (current()) setState(() => _error = error);
    }
  }

  Future<DiskReport> _read(
    String? path,
    void Function(int) onProgress,
    Future<void> stop,
  ) async {
    final storage = _storage;
    final folder =
        path ?? (storage is LocalVaultStorage ? storage.syncIdentity : null);
    if (folder != null) {
      return (
        scan: await _scanFolder(folder, onProgress, stop),
        disk: await diskFree(folder),
      );
    }
    // A vault in a folder Android shares with the app has no plain path.
    final entries = await storage.list(recursive: true);
    return (
      scan: buildDiskTree(
        'This vault',
        listerOf([
          for (final e in entries)
            if (!e.isDirectory) (path: e.path, size: e.size ?? 0),
        ]),
      ),
      disk: switch (storage) {
        AndroidTreeVaultStorage(:final uri) => switch (diskOfTree(uri)) {
          final disk? => await diskFree(disk),
          null => null,
        },
        _ => null,
      },
    );
  }

  Future<void> _appFiles() async {
    final shown = _stop;
    final Directory support;
    try {
      support = await getApplicationSupportDirectory();
    } catch (error) {
      // Another folder was chosen meanwhile.
      if (!mounted || !identical(_stop, shown)) return;
      _stop?.complete();
      _stop = null;
      setState(() {
        _report = null;
        _error = error;
        _retry = _appFiles;
      });
      return;
    }
    if (!mounted || !identical(_stop, shown)) return;
    // On a phone the folder above holds everything the app keeps.
    await _scan(isDesktopPlatform ? support.path : support.parent.path);
  }

  Future<void> _pick() async {
    final path = await FilePicker.getDirectoryPath(
      dialogTitle: 'Folder to look at',
    );
    if (path != null && mounted) await _scan(path);
  }

  Future<void> _open(String below, SizeNode node) async {
    final storage = _storage;
    final root =
        _path ?? (storage is LocalVaultStorage ? storage.syncIdentity : null);
    if (root == null) return;
    final path = below.isEmpty ? root : '$root/$below';
    // A folder opens; a file is shown by opening the folder it is in.
    final folder = node.kind == 'folder' ? path : File(path).parent.path;
    if (!await launchExternalUri(Uri.directory(folder)) && mounted) {
      showSnack(context, 'Could not open $folder');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Disk space'),
      actions: [
        PopupMenuButton<VoidCallback>(
          key: const Key('disk-space-folder'),
          tooltip: 'Choose what to look at',
          icon: const Icon(AppIcons.folderOpen),
          onSelected: (run) => run(),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: () => unawaited(_scan(null)),
              child: const Text('This vault'),
            ),
            PopupMenuItem(
              value: () => unawaited(_appFiles()),
              child: const Text("The app's own files"),
            ),
            if (widget.canPick ?? isDesktopPlatform)
              PopupMenuItem(
                value: () => unawaited(_pick()),
                child: const Text('Another folder…'),
              ),
          ],
        ),
      ],
    ),
    body: _body(context),
  );

  Widget _body(BuildContext context) {
    if (_error != null) {
      return AppEmptyState.error(
        title: 'Could not read this folder',
        hint: 'Check that it still exists and that the app may read it.',
        details: '$_error',
        primaryAction: FilledButton(
          onPressed: () => unawaited(_retry()),
          child: const Text('Try again'),
        ),
      );
    }
    final report = _report;
    if (report == null) {
      return AppEmptyState(
        icon: Icons.donut_large_outlined,
        title: _files == 0 ? 'Measuring…' : 'Measuring… $_files files so far',
        hint: '',
        loading: true,
      );
    }
    final scan = report.scan, disk = report.disk;
    return ListView(
      padding: const EdgeInsets.all(kSpace16),
      children: [
        Text(
          [
            scan.tree.title,
            '${scan.files} ${scan.files == 1 ? 'file' : 'files'}',
            if (disk != null)
              '${sizeInWords(disk.free)} free of ${sizeInWords(disk.total)}',
            if (scan.unread > 0)
              '${scan.unread} ${scan.unread == 1 ? 'folder' : 'folders'} '
                  'could not be read',
          ].join(' · '),
          key: const Key('disk-space-summary'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: kSpace8),
        SizeTreeView(tree: scan.tree, onOpen: isDesktopPlatform ? _open : null),
        const SizedBox(height: kSpace16),
        Text(
          'Nothing is deleted here. Highlighted files can usually be made or '
          'downloaded again; close the program that uses them first.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// [scanDiskSpace] beside the UI, stopped when [stop] completes. The tree
/// comes back as text: see `LocalVaultStorage.list` for why not as objects.
Future<DiskScan> _scanFolder(
  String root,
  void Function(int files) onProgress,
  Future<void> stop,
) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(
    _scanEntry,
    (root, port.sendPort),
    onError: port.sendPort,
    onExit: port.sendPort,
  );
  unawaited(
    stop.then((_) {
      isolate.kill(priority: Isolate.immediate);
      port.close();
    }),
  );
  await for (final message in port) {
    switch (message) {
      case int files:
        onProgress(files);
      case (String tree, int files, int unread):
        port.close();
        return (
          tree: SizeTree.fromJson(jsonDecode(tree) as Map<String, dynamic>),
          files: files,
          unread: unread,
        );
      case [final Object error, _]:
        port.close();
        throw FileSystemException('$error', root);
      case null:
        port.close();
    }
  }
  throw FileSystemException('The scan was stopped', root);
}

void _scanEntry((String, SendPort) job) {
  final (root, port) = job;
  final scan = scanDiskSpace(root, onProgress: port.send);
  port.send((jsonEncode(scan.tree.toJson()), scan.files, scan.unread));
}
