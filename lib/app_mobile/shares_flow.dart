part of '../app_mobile.dart';

/// Sharing (docs/sharing.md): the owner's Shares sheet and editor, and
/// opening a `.tylogshare` someone sent into a read-only shared space.
extension _SharesFlow on _HomeScreenState {
  Future<void> _showShares() async {
    if (dirty && !await _save(syncAfter: false)) return;
    final v = vault;
    if (!mounted || v == null) return;
    final shares = await listShareRecords(v.storage);
    final hasFamily =
        (index?.notes.any((n) => n.tags.contains('family-tree')) ?? false) &&
        !shares.any((s) => s.select.tags.contains('family-tree'));
    if (!mounted) return;
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (context) => SharesSheet(
        shares: shares,
        onOpen: (share) => unawaited(_editShare(share)),
        onNew: () => unawaited(
          _editShare(
            newShareRecord(name: 'New share', tags: const [], password: true),
            isNew: true,
          ),
        ),
        onNewFamily: hasFamily
            ? () => unawaited(_newFamilyShare(shares))
            : null,
      ),
    );
  }

  Future<void> _newFamilyShare(List<ShareRecord> existing) async {
    final v = vault;
    if (v == null) return;
    // The saved family trees go along, with the person each is drawn for.
    final boards = <String>[];
    final centres = <String>[];
    if (await v.storage.exists('boards')) {
      for (final entry in await v.storage.list(path: 'boards')) {
        final name = entry.path.split('/').last;
        if (!name.startsWith('family') || !name.endsWith('.board.json')) {
          continue;
        }
        final id = name.substring(0, name.length - '.board.json'.length);
        final board = await readBoard(v.storage, id);
        if (board == null) continue;
        boards.add(id);
        if (board.scopeEntity case final person?) centres.add(person);
      }
    }
    final base = newShareRecord(
      name: 'Family tree',
      tags: const ['family-tree'],
      family: true,
    );
    final record = ShareRecord.fromJson({
      ...base.toJson(),
      'id': _freeShareId(base.id, existing),
      'boards': boards,
      'select': ShareSelect(
        tags: const ['family-tree'],
        idPrefixes: centres,
      ).toJson(),
    });
    await _editShare(record, isNew: true);
  }

  String _freeShareId(String id, List<ShareRecord> existing) {
    final taken = {for (final s in existing) s.id};
    var candidate = id;
    for (var n = 2; taken.contains(candidate); n++) {
      candidate = '$id-$n';
    }
    return candidate;
  }

  Future<void> _editShare(ShareRecord initial, {bool isNew = false}) async {
    final v = vault;
    final idx = index;
    if (!mounted || v == null || idx == null) return;
    final result = await showAppSheet<ShareEditResult>(
      context,
      isScrollControlled: true,
      builder: (context) => ShareEditorSheet(
        initial: initial,
        preview: (record) => previewShare(v.storage, idx, record),
      ),
    );
    if (result == null || !mounted || vault != v) return;
    var record = result.record;
    if (isNew) {
      final existing = await listShareRecords(v.storage);
      final base = newShareRecord(name: record.name, tags: const []).id;
      record = ShareRecord.fromJson({
        ...record.toJson(),
        'id': initial.id == 'new-share'
            ? _freeShareId(base, existing)
            : initial.id,
      });
    }
    try {
      await writeShareRecord(v.storage, record);
      if (!result.send) {
        if (mounted) showSnack(context, 'Saved ${record.name}');
        return;
      }
      _magicFeedback('Building ${record.name}…');
      final file = await buildShareFile(
        v.storage,
        idx,
        record,
        ownerName: record.from,
      );
      if (!mounted) return;
      if (file.passphrase case final phrase?) {
        await showDialog<void>(
          context: context,
          builder: (context) => SharePassphraseDialog(
            name: record.name,
            passphrase: phrase,
            onCopy: () {
              unawaited(Clipboard.setData(ClipboardData(text: phrase)));
              showSnack(context, 'Passphrase copied');
            },
          ),
        );
        if (!mounted) return;
      }
      await _shareFileBytes(
        '${record.name} v${file.version}',
        file.bytes,
        extension: 'tylogshare',
        mimeType: 'application/octet-stream',
      );
    } catch (error) {
      if (mounted) showSnack(context, 'Could not share: $error');
    }
  }

  /// Vaults -> Open shared file: pick a `.tylogshare`, unlock it, install it
  /// into its shared space and open that space.
  Future<void> _openSharedFile() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (dirty && !await _save(syncAfter: false)) return;
    final picked = await FilePicker.pickFiles();
    final path = picked.isEmpty ? null : picked.single.path;
    if (path == null || !mounted) return;
    await _openSharedBytes(await File(path).readAsBytes());
  }

  Future<void> _openSharedBytes(Uint8List bytes) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    SharePackageContents? contents;
    String? passphrase;
    var wrong = false;
    while (contents == null) {
      try {
        contents = await readShareFile(bytes, passphrase: passphrase);
      } on AgeNoMatch catch (error) {
        if (!mounted) return;
        if (!error.needsPassphrase) {
          showSnack(context, 'This share is locked to other devices');
          return;
        }
        passphrase = await showDialog<String>(
          context: context,
          builder: (context) => OpenSharePassphraseDialog(wrong: wrong),
        );
        if (passphrase == null) return;
        wrong = true;
      } on FormatException catch (error) {
        if (mounted) showSnack(context, 'Not a share file: ${error.message}');
        return;
      }
    }
    try {
      final opened = await openSharedPackage(registry, contents);
      if (!mounted) return;
      await registry.select(opened.entry);
      await _openVault(opened.entry);
      if (!mounted) return;
      final from = contents.owner.isEmpty ? '' : ' from ${contents.owner}';
      showSnack(
        context,
        opened.result.previousVersion == null
            ? 'Opened ${contents.name}$from'
            : 'Updated ${contents.name} to version ${contents.version}',
      );
      final open = contents.open;
      if (open != null && open.startsWith('boards/')) {
        final id = open
            .substring('boards/'.length)
            .replaceFirst(RegExp(r'\.board\.json$'), '');
        final board = await readBoard(opened.entry.storage, id);
        if (board != null && mounted) _openBoardScreen(context, board);
      }
    } on StateError catch (error) {
      if (mounted) showSnack(context, error.message);
    }
  }
}
