import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart' show sizeInWords;
import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../../nextcloud_sync.dart' show isTextSyncPath;
import '../../settled_pages.dart';
import '../../sync_versions.dart';
import 'package:anthorum_ui/table/content_list.dart';
import '../../vault.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/snack.dart';

/// A longer text is cut here: one text widget does not scroll a whole book.
const _shownCharacters = 20000;

// Surface: settingsSync
// Frame: sync_versions_page, sync_version_sheet
/// The copies sync kept before it replaced files, by file. A tap shows one,
/// with Restore.
class SyncVersionsPage extends StatefulWidget {
  const SyncVersionsPage({
    super.key,
    required this.vault,
    this.onChanged,
    this.deviceNames = const {},
  });

  final Vault vault;

  /// The names of the paired devices by id.
  final Map<String, String> deviceNames;

  /// Told the path after a restore or its undo, to reload what shows it.
  final ValueChanged<String>? onChanged;

  @override
  State<SyncVersionsPage> createState() => _SyncVersionsPageState();
}

class _SyncVersionsPageState extends State<SyncVersionsPage> {
  List<SyncVersion> _versions = const [];
  bool _loading = true;
  Object? _error;
  Map<String, String> _boardTitles = const {};
  Map<String, SettledPage> _settled = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var versions = const <SyncVersion>[];
    var titles = const <String, String>{};
    var settled = const <String, SettledPage>{};
    Object? failed;
    try {
      versions = await listSyncVersions(widget.vault.storage);
      titles = await _readBoardTitles(versions);
      settled = {
        for (final page in await listSettledPages(widget.vault.storage))
          page.copyPath: page,
      };
    } catch (error) {
      failed = error;
    }
    if (!mounted) return;
    setState(() {
      _versions = versions;
      _boardTitles = titles;
      _settled = settled;
      _error = failed;
      _loading = false;
    });
  }

  /// The file's name; for a whiteboard, whose file is named by its id, the
  /// title in the copy.
  String _name(SyncVersion version) =>
      _boardTitles[version.copyPath] ?? version.path.split('/').last;

  Future<Map<String, String>> _readBoardTitles(
    List<SyncVersion> versions,
  ) async {
    final titles = <String, String>{};
    for (final version in versions) {
      if (!version.path.endsWith('.board.json')) continue;
      try {
        final board = jsonDecode(
          await widget.vault.storage.readText(version.copyPath),
        );
        if (board case {'title': final String title} when title.isNotEmpty) {
          titles[version.copyPath] = title;
        }
      } catch (_) {
        // The file's name stands.
      }
    }
    return titles;
  }

  /// Why this copy is here, when sync chose without a question.
  String _why(SyncVersion version) {
    final page = _settled[version.copyPath];
    if (page == null) return '';
    final other = page.peerId == null
        ? 'the server'
        : widget.deviceNames[page.peerId] ?? 'the other device';
    return page.keptHere
        ? ' · came from $other, the copy here was kept'
        : ' · replaced by the copy from $other';
  }

  static String _saved(SyncVersion version) =>
      shortStamp(version.at.toIso8601String());

  /// The text of the copy, null for a file without text.
  Future<String?> _text(SyncVersion version) async {
    if (!isTextSyncPath(version.path)) return null;
    try {
      final text = utf8.decode(
        await widget.vault.storage.readBytes(version.copyPath),
      );
      return text.length <= _shownCharacters
          ? text
          : '${text.substring(0, _shownCharacters)}…';
    } catch (_) {
      return 'The text of this version could not be read '
          '(${sizeInWords(version.size)}).';
    }
  }

  Future<void> _show(SyncVersion version) async {
    final text = await _text(version);
    if (!mounted) return;
    // Frame: sync_version_sheet
    final restore = await showAppSheet<bool>(
      context,
      isScrollControlled: true,
      builder: (context) => AppSheet(
        title: _name(version),
        subtitle: '${version.path} · ${_saved(version)}',
        trailing: FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Restore'),
        ),
        children: [Text(text ?? sizeInWords(version.size))],
      ),
    );
    if (restore == true && mounted) await _restore(version);
  }

  Future<void> _restore(SyncVersion version) async {
    final SyncRestore done;
    try {
      done = await restoreSyncVersion(widget.vault, version);
    } catch (_) {
      if (mounted) showSnack(context, 'Could not restore ${_name(version)}');
      return;
    }
    widget.onChanged?.call(done.path);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    showUndoSnack(
      context,
      'Restored ${_name(version)}',
      () => unawaited(_undo(done, _name(version), messenger)),
    );
    await _load();
  }

  /// The message outlives this page, so [messenger] says what went wrong.
  Future<void> _undo(
    SyncRestore done,
    String name,
    ScaffoldMessengerState messenger,
  ) async {
    String? problem;
    try {
      if (await undoSyncRestore(widget.vault, done)) {
        widget.onChanged?.call(done.path);
      } else {
        problem = '$name changed since, so it was left as it is';
      }
    } catch (_) {
      problem = 'Could not undo the restore of $name';
    }
    if (problem != null) showSnackOn(messenger, problem);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Older versions')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kSpace16,
              kSpace8,
              kSpace16,
              kSpace8,
            ),
            child: Text(
              'Copies taken before sync replaced or deleted a file. They stay '
              '30 days, only on this device. Files over 10 MB have none.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: _error == null
                ? _list()
                : AppEmptyState.error(
                    title: 'Could not read the older versions',
                    hint: 'They may still be there. Try again.',
                    details: '$_error',
                    primaryAction: FilledButton(
                      onPressed: () => unawaited(_load()),
                      child: const Text('Retry'),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _list() => ContentList<SyncVersion>(
    name: 'sync-versions',
    title: 'Older versions',
    icon: Icons.history,
    items: _versions,
    fields: [
      ContentField(
        const TableColumn(
          'name',
          ColumnType.text,
          label: 'Name',
          readOnly: true,
        ),
        _name,
      ),
      ContentField(
        TableColumn(
          'file',
          ColumnType.select,
          label: 'File',
          readOnly: true,
          options: {for (final version in _versions) version.path}.toList()
            ..sort(),
        ),
        (version) => version.path,
      ),
      ContentField(
        const TableColumn(
          'saved',
          ColumnType.text,
          label: 'Saved',
          readOnly: true,
        ),
        _saved,
      ),
      ContentField(
        const TableColumn(
          'size',
          ColumnType.text,
          label: 'Size',
          readOnly: true,
        ),
        (version) => sizeInWords(version.size),
      ),
    ],
    pathOf: (version) => version.copyPath,
    modifiedOf: (version) => version.at.millisecondsSinceEpoch,
    onOpen: (version) => unawaited(_show(version)),
    home: const DatabaseView(id: 'all', name: 'All', group: 'file'),
    cardOf: (context, version) => AppTile(
      key: ValueKey(version.copyPath),
      icon: Icons.history,
      title: _name(version),
      subtitle:
          '${_saved(version)} · ${sizeInWords(version.size)}${_why(version)}',
      onTap: () => unawaited(_show(version)),
    ),
    emptyTitle: 'No older versions',
    emptyHint: 'A copy is kept here when sync replaces a file.',
    loading: _loading,
  );
}
