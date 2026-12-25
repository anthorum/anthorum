part of '../app_mobile.dart';

/// Sharing (docs/sharing.md): the owner's Shares sheet and editor, and
/// opening a `.anthorumshare` someone sent into a read-only shared space.
extension _SharesFlow on _HomeScreenState {
  Future<void> _showShares() async {
    if (dirty && !await _save(syncAfter: false)) return;
    final v = vault;
    if (!mounted || v == null) return;
    final space = workspace.shareSpace;
    if (space != null) {
      final source = vaultRegistry?.active.shareSource;
      const phone = ScreenshotsSource();
      final autoSend = await readScreenshotsSend(v.storage);
      final reviewed = await countSpaceReviewNotes(v.storage);
      if (!mounted) return;
      await showAppSheet<void>(
        context,
        builder: (context) => SharesSheet(
          shares: const [],
          onOpen: (_) {},
          onNew: () {},
          space: space,
          liveSource: source?.name,
          onLive: () => unawaited(
            source == null ? _joinLiveShare(space) : _checkLiveShare(),
          ),
          onSendScreenshots: () => unawaited(_sendShareScreenshots()),
          sendNewScreenshots: autoSend.on,
          onSendNewScreenshotsChanged: phone.available
              ? (on) => _setSendNewScreenshots(v.storage, on)
              : null,
          reviewNotes: reviewed,
          onSendReview: () => unawaited(_sendReviewBack(space)),
        ),
      );
      return;
    }
    final group = await readGroupSpace(v.storage);
    if (group != null) return _showGroup(group);
    final shares = await listShareRecords(v.storage);
    final recipients = vaultRegistry?.active.shareRecipients ?? const [];
    final hasFamily =
        (index?.notes.any((n) => n.tags.contains('family-tree')) ?? false) &&
        !shares.any((s) => s.select.tags.contains('family-tree'));
    if (!mounted) return;
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (context) => SharesSheet(
        shares: shares,
        liveDevices: _liveDevices(recipients),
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

  Map<String, int> _liveDevices(List<PeerEntry> recipients) {
    final counts = <String, int>{};
    for (final recipient in recipients) {
      for (final share in recipient.shares) {
        counts[share] = (counts[share] ?? 0) + 1;
      }
    }
    return counts;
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
        devices: [
          for (final r in vaultRegistry?.active.shareRecipients ?? const [])
            if (r.shares.contains(initial.id)) (id: r.nodeId, name: r.name),
        ],
        onRemoveDevice: (id) => _removeShareDevices(initial, [id]),
        canRemove: !isNew,
      ),
    );
    if (result == null || !mounted || vault != v) return;
    if (result.action == ShareEditAction.remove) {
      await _removeShare(initial);
      return;
    }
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
      if (result.action == ShareEditAction.save) {
        if (mounted) showSnack(context, 'Saved ${record.name}');
        return;
      }
      if (result.action == ShareEditAction.invite) {
        await _inviteToShare(record);
        return;
      }
      _magicFeedback('Building ${record.name}…');
      final file = await buildShareFile(v.storage, idx, record);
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
        extension: 'anthorumshare',
        mimeType: 'application/octet-stream',
      );
    } catch (error) {
      if (mounted) showSnack(context, 'Could not share: $error');
    }
  }

  /// Stops sending [share] to the devices [ids], and stops taking files from
  /// them.
  Future<void> _removeShareDevices(ShareRecord share, List<String> ids) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    final service = _p2p;
    if (service != null) {
      for (final id in ids) {
        await service.removeRecipient(id, shareId: share.id);
      }
    } else if (ids.isNotEmpty) {
      await registry.setShareRecipients(registry.active.id, [
        for (final r in registry.active.shareRecipients)
          if (!ids.contains(r.nodeId) || !r.shares.contains(share.id))
            r
          else if (r.shares.length > 1)
            r.copyWith(shares: [...r.shares]..remove(share.id)),
      ]);
    }
  }

  /// Asks first (live devices lose it, sent files stay out), then stops
  /// sending it to every live device and deletes the share.
  Future<void> _removeShare(ShareRecord share) async {
    final v = vault;
    final registry = vaultRegistry;
    if (v == null || registry == null) return;
    final recipients = [
      for (final r in registry.active.shareRecipients)
        if (r.shares.contains(share.id)) r,
    ];
    if (!await confirmRemoveShare(
          context,
          share.name,
          liveDevices: recipients.length,
        ) ||
        !mounted ||
        vault != v) {
      return;
    }
    try {
      await _removeShareDevices(share, [for (final r in recipients) r.nodeId]);
      await v.storage.delete(shareRecordPath(share.id));
      if (mounted) showSnack(context, 'Removed ${share.name}');
    } catch (error) {
      if (mounted) showSnack(context, 'Could not remove: $error');
    }
  }

  /// Owner: makes sure the newest package is ready, then shows a one-time
  /// code that puts a device on [record]'s live updates. The P2P node stays
  /// on while the vault has recipients, to serve them.
  Future<void> _inviteToShare(ShareRecord record) async {
    final v = vault;
    final idx = index;
    if (v == null || idx == null) return;
    _magicFeedback('Preparing ${record.name}…');
    await currentLivePackage(v.storage, idx, record.id);
    await _startP2p(force: true);
    final service = _p2p;
    if (!mounted || service == null) return;
    if (!service.running) {
      showSnack(context, service.unavailable ?? 'P2P is off');
      return;
    }
    final code = await service.shareInviteCode(record.id);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => ShareInviteDialog(
        name: record.name,
        code: code,
        onCopy: () {
          unawaited(Clipboard.setData(ClipboardData(text: code)));
          showSnack(context, 'Code copied');
        },
      ),
    );
    // Keep the node for the code's 10 minutes even with no recipient yet:
    // the other device may type it after this dialog closed.
  }

  /// Shared space: joins the owner's live updates with the code their
  /// device shows, then fetches the newest version.
  Future<void> _joinLiveShare(ShareSpaceRecord space) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    var wrong = false;
    while (true) {
      if (!mounted) return;
      final code = await showDialog<String>(
        context: context,
        builder: (context) => JoinShareDialog(
          owner: space.owner.isEmpty ? 'the sender' : space.owner,
          wrong: wrong,
        ),
      );
      if (code == null || !mounted) return;
      await _startP2p(force: true);
      final service = _p2p;
      if (!mounted || service == null) return;
      if (!service.running) {
        showSnack(context, service.unavailable ?? 'P2P is off');
        return;
      }
      try {
        final source = await service.joinShare(code);
        await registry.setShareSource(registry.active.id, source);
        await _checkLiveShare();
        return;
      } on PeerError {
        wrong = true;
      }
    }
  }

  /// Shared space: fetches a newer version from the owner's device, if any.
  /// [quiet] reports only an update (the check on opening the space).
  Future<void> _checkLiveShare({bool quiet = false}) async {
    final registry = vaultRegistry;
    final source = registry?.active.shareSource;
    if (registry == null || source == null) return;
    final entry = registry.active;
    await _startP2p(force: true);
    final service = _p2p;
    if (service == null || !service.running) {
      if (mounted && !quiet) {
        showSnack(context, service?.unavailable ?? 'P2P is off');
      }
      return;
    }
    final fetched = await service.fetchShare(source);
    if (fetched.status != LiveShareStatus.unavailable) {
      // New phone screenshots, when the space sends them by itself.
      try {
        await sendNewScreenshots(
          space: entry.storage,
          send: (files) => service.sendShareDrops(source, files),
        );
      } catch (_) {
        // The owner switched it off or went offline: the next check retries.
      }
    }
    // Notes the owner's AI finished from screenshots sent earlier.
    final read = fetched.status == LiveShareStatus.unavailable
        ? const <String>[]
        : await service.fetchShareDropResults(source);
    if (fetched.status == LiveShareStatus.updated || read.isNotEmpty) {
      await workspace.refreshIndex(updateStatus: false, always: true);
    }
    if (read.isNotEmpty && mounted) {
      showSnack(
        context,
        '${read.length} ${read.length == 1 ? 'note' : 'notes'} '
        'back from ${source.name}',
      );
    }
    if (mounted) {
      switch (fetched.status) {
        case LiveShareStatus.updated:
          showSnack(context, 'Updated to version ${fetched.version}');
        case LiveShareStatus.upToDate when !quiet:
          showSnack(context, 'Up to date, version ${fetched.version}');
        case LiveShareStatus.unavailable when !quiet:
          showSnack(
            context,
            'Could not reach ${source.name}: ${fetched.error ?? 'offline'}',
          );
        default:
      }
    }
    // A shared space serves nothing: the node goes once the check is done.
    if (registry.active.id == entry.id &&
        registry.active.peers.isEmpty &&
        registry.active.shareRecipients.isEmpty) {
      await _stopP2p();
    }
  }

  /// Shared space -> Send pictures or recordings: picks files and sends them to
  /// the owner's device, whose AI reads them (decision 0059); the notes arrive
  /// with a later "Check for updates".
  Future<void> _sendShareScreenshots() async {
    final source = vaultRegistry?.active.shareSource;
    if (source == null) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: dropPickExtensions,
    );
    if (picked.isEmpty || !mounted) return;
    await _startP2p(force: true);
    final service = _p2p;
    if (service == null || !service.running) {
      if (mounted) showSnack(context, service?.unavailable ?? 'P2P is off');
      return;
    }
    String message;
    try {
      final files = <(String, Uint8List)>[
        for (final file in picked) (file.name, await file.readAsBytes()),
      ];
      final sent = await service.sendShareDrops(source, files);
      message = sent == 0
          ? 'Nothing sent: only pictures and recordings up to 20 MB'
          : 'Sent $sent to ${source.name}; notes arrive with Check for updates';
    } on DropRefused catch (error) {
      message = 'Not sent: ${error.message}';
    } on PeerError catch (error) {
      message = 'Could not reach ${source.name}: ${error.message}';
    } on Exception {
      // The tunnel is cut: the computer is off, or this phone was removed.
      message = 'Not sent: ${source.name} is off or no longer takes your files';
    }
    if (mounted) showSnack(context, message);
  }

  /// Shared space -> Send new screenshots: asks for photo access when turned
  /// on, and starts from now so older screenshots never leave the phone.
  Future<bool> _setSendNewScreenshots(VaultStorage space, bool on) async {
    if (on && !await const ScreenshotsSource().requestAccess()) {
      if (mounted) {
        showSnack(context, 'Anthorum needs photo access to send screenshots');
      }
      return false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final old = await readScreenshotsSend(space);
    await writeScreenshotsSend(
      space,
      ScreenshotsSend(on: on, since: on && !old.on ? now : old.since),
    );
    return on;
  }

  /// Vaults -> Open shared file: pick a `.anthorumshare`, unlock it, install it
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
    final group = peekGroupBundle(bytes);
    if (group != null) return _openGroupBytes(registry, bytes, group);
    // A `.anthorumreview` coming back from a reader goes into the open vault.
    final ReviewPackageContents review;
    try {
      review = parseReviewPackage(bytes);
    } on FormatException {
      return _openShareBytes(registry, bytes);
    }
    await _installReviewBytes(review);
  }

  /// Shared space -> Send review back: the reader's review notes as a
  /// `.anthorumreview` for the owner (docs/sharing.md, Review back).
  Future<void> _sendReviewBack(ShareSpaceRecord space) async {
    final v = vault;
    if (v == null) return;
    const namePath = 'mine/reviewer.json';
    String? saved;
    try {
      if (await v.storage.exists(namePath)) {
        saved =
            (jsonDecode(await v.storage.readText(namePath)) as Map)['name']
                as String?;
      }
    } catch (_) {}
    if (!mounted) return;
    final name = (await _askText(
      'Your name, shown to ${space.owner.isEmpty ? 'the sender' : space.owner}',
      initialValue: saved,
    ))?.trim();
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await v.storage.createDirectory('mine');
      await v.storage.writeText(namePath, jsonEncode({'name': name}));
      final package = await buildReviewPackage(
        v.storage,
        reviewer: name,
        reviewerId: reviewerIdFromName(name),
        builtAt: DateTime.now(),
      );
      if (!mounted) return;
      await _shareFileBytes(
        '${space.name} review',
        package.zip,
        extension: 'anthorumreview',
        mimeType: 'application/octet-stream',
      );
    } catch (error) {
      if (mounted) showSnack(context, 'Could not build the review: $error');
    }
  }

  /// Owner: installs a reader's review beside the shared notes.
  Future<void> _installReviewBytes(ReviewPackageContents review) async {
    final v = vault;
    if (v == null) return;
    if (workspace.shareSpace != null) {
      showSnack(context, 'Open your own vault to add a review');
      return;
    }
    try {
      final result = await installReview(
        v.storage,
        review,
        ownerId: await ensureShareOwnerId(v.storage),
      );
      if (!mounted) return;
      unawaited(workspace.refreshIndex(always: true));
      showSnack(
        context,
        'Review from ${review.reviewer}: ${result.annotations} '
        '${result.annotations == 1 ? 'mark' : 'marks'} in '
        '${result.written.length} ${result.written.length == 1 ? 'note' : 'notes'}',
      );
    } on StateError catch (error) {
      if (mounted) showSnack(context, error.message);
    }
  }

  Future<void> _openShareBytes(VaultRegistry registry, Uint8List bytes) async {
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
      } else if (open != null) {
        await _openPath(open);
      }
    } on StateError catch (error) {
      if (mounted) showSnack(context, error.message);
    }
  }
}
