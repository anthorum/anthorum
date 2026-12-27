import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        AgeNoMatch,
        Board,
        buildReviewPackage,
        ensureShareOwnerId,
        GroupSpace,
        installReview,
        listShareRecords,
        parseReviewPackage,
        peekGroupBundle,
        readBoard,
        readGroupSpace,
        readShareFile,
        reviewerIdFromName,
        ReviewPackageContents,
        SharePackageContents,
        ShareRecord,
        shareRecordPath,
        ShareSelect,
        ShareSpaceRecord,
        writeShareRecord;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typst_flutter/typst_flutter.dart';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../p2p/live_share.dart' show LiveShareStatus, dropPickExtensions;
import '../p2p/p2p_service.dart';
import '../p2p/peer_entry.dart';
import '../review/review_store.dart';
import '../screenshots_auto_send.dart';
import '../share_spaces.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../widgets/share_sheets.dart';
import 'home_flow.dart';

/// What [SharesFlow] needs from the home screen besides [HomeHost].
abstract interface class SharesHost implements HomeHost {
  Future<String?> askText(String title, {String? initialValue});

  void magicFeedback(String message);

  void openBoardScreen(BuildContext context, Board board);

  Future<bool> openGroupBytes(
    VaultRegistry registry,
    Uint8List bytes,
    ({String from, bool invite, String name, String space}) peek, {
    VoidCallback? later,
  });

  Future<void> openVault(VaultEntry entry, {String? trigger});

  P2pService? get p2pService;

  Future<bool> shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  });

  Future<void> showGroup(GroupSpace space);

  Future<void> startP2p({bool force, bool shown});

  Future<void> stopP2p();
}

/// Sharing (docs/sharing.md): the owner's Shares sheet and editor, and
/// opening a `.anthorumshare` someone sent into a read-only shared space.
class SharesFlow extends HomeFlow<SharesHost> {
  SharesFlow(super.home);

  final _shareTurns = LiveShareTurns();

  Future<void> showShares() async {
    if (dirty && !await save(syncAfter: false)) return;
    final v = vault;
    if (!context.mounted || v == null) return;
    final space = workspace.shareSpace;
    if (space != null) {
      final source = vaultRegistry?.active.shareSource;
      const phone = ScreenshotsSource();
      final autoSend = await readScreenshotsSend(v.storage);
      final reviewed = await countSpaceReviewNotes(v.storage);
      if (!context.mounted) return;
      await showAppSheet<void>(
        context,
        builder: (context) => SharesSheet(
          shares: const [],
          onOpen: (_) {},
          onNew: () {},
          space: space,
          liveSource: source == null ? null : ownerName(space, source),
          onLive: () => unawaited(
            source == null ? _joinLiveShare(space) : checkLiveShare(),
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
    if (group != null) return home.showGroup(group);
    final shares = await listShareRecords(v.storage);
    final recipients = vaultRegistry?.active.shareRecipients ?? const [];
    final hasFamily =
        (index?.notes.any((n) => n.tags.contains('family-tree')) ?? false) &&
        !shares.any((s) => s.select.tags.contains('family-tree'));
    if (!context.mounted) return;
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
    var idx = index;
    if (!context.mounted || v == null || idx == null) return;
    final result = await showAppSheet<ShareEditResult>(
      context,
      isScrollControlled: true,
      builder: (context) => ShareEditorSheet(
        initial: initial,
        // The file is built from the index of the list last shown.
        preview: (r) => previewShare(v.storage, idx = index ?? idx!, r),
        devices: [
          for (final r in vaultRegistry?.active.shareRecipients ?? const [])
            if (r.shares.contains(initial.id)) (id: r.nodeId, name: r.name),
        ],
        onRemoveDevice: (id) => removeShareDevices(
          vaultRegistry!,
          home.p2pService,
          initial.id,
          [id],
        ),
        canRemove: !isNew,
      ),
    );
    if (result == null || !context.mounted || vault != v) return;
    if (result.action == ShareEditAction.remove) return _removeShare(initial);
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
        if (context.mounted) showSnack(context, 'Saved ${record.name}');
        return;
      }
      if (result.action == ShareEditAction.invite) {
        await _inviteToShare(record);
        return;
      }
      home.magicFeedback('Building ${record.name}…');
      final file = await buildShareFile(v.storage, idx!, record);
      if (!context.mounted) return;
      if (file.passphrase case final phrase?) {
        await showDialog<void>(
          context: context,
          builder: (context) => SharePassphraseDialog(
            name: record.name,
            passphrase: phrase,
            onCopy: () => copyText(context, phrase, said: 'Passphrase copied'),
          ),
        );
        if (!context.mounted) return;
      }
      await home.shareFileBytes(
        '${record.name} v${file.version}',
        file.bytes,
        extension: 'anthorumshare',
        mimeType: 'application/octet-stream',
      );
    } catch (error) {
      if (context.mounted) showShareError(context, 'share', error);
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
        !context.mounted ||
        vault != v) {
      return;
    }
    try {
      await removeShareDevices(registry, home.p2pService, share.id, [
        for (final r in recipients) r.nodeId,
      ]);
      await v.storage.delete(shareRecordPath(share.id));
      if (context.mounted) showSnack(context, 'Removed ${share.name}');
    } catch (error) {
      if (context.mounted) showShareError(context, 'remove the share', error);
    }
  }

  /// Owner: makes sure the newest package is ready, then shows a one-time
  /// code that puts a device on [record]'s live updates. The P2P node stays
  /// on while the vault has recipients, to serve them.
  Future<void> _inviteToShare(ShareRecord record) async {
    final v = vault;
    final idx = index;
    if (v == null || idx == null) return;
    home.magicFeedback('Preparing ${record.name}…');
    await currentLivePackage(v.storage, idx, record.id);
    await home.startP2p(force: true, shown: true);
    final service = home.p2pService;
    if (!context.mounted || service == null) return;
    if (!service.running) {
      showSnack(context, service.unavailable ?? kDeviceSyncOff);
      return;
    }
    final code = await service.shareInviteCode(record.id);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => ShareInviteDialog(
        name: record.name,
        code: code,
        onCopy: () => copyText(context, code, said: 'Code copied'),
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
      if (!context.mounted) return;
      final code = await showDialog<String>(
        context: context,
        builder: (context) => JoinShareDialog(
          owner: space.owner.isEmpty ? 'the sender' : space.owner,
          wrong: wrong,
        ),
      );
      if (code == null || !context.mounted) return;
      await home.startP2p(force: true, shown: true);
      final service = home.p2pService;
      if (!context.mounted || service == null) return;
      if (!service.running) {
        showSnack(context, service.unavailable ?? kDeviceSyncOff);
        return;
      }
      try {
        final source = await service.joinShare(code);
        await registry.setShareSource(registry.active.id, source);
        await checkLiveShare();
        return;
      } on PeerError {
        wrong = true;
      } catch (error) {
        if (context.mounted) {
          showShareError(context, 'join the live updates', error);
        }
        return;
      }
    }
  }

  /// Shared space: fetches a newer version; [quiet] reports only an update.
  Future<void> checkLiveShare({bool quiet = false}) => _withShareSource((
    service,
    source,
    space,
    name,
  ) async {
    if (!quiet) home.magicFeedback('Asking $name…');
    final fetched = await service.fetchShare(source);
    List<String>? back;
    if (fetched.status != LiveShareStatus.unavailable) {
      // New phone screenshots, when the space sends them by itself.
      try {
        await sendNewScreenshots(
          space: space,
          send: (files) => service.sendShareDrops(source, files),
        );
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('send screenshots', error, stack));
      }
      // Notes the owner's AI finished from files sent earlier.
      back = await service.fetchShareDropResults(source);
    }
    if (fetched.status == LiveShareStatus.updated ||
        (back?.isNotEmpty ?? false)) {
      await workspace.refreshIndex(updateStatus: false, always: true);
    }
    final news = liveShareNews(name, fetched, back, quiet: quiet);
    if (news != null && context.mounted) showSnack(context, news);
  }, quiet: quiet);

  /// Runs [use] with the direct link to the owner; it goes after the last use.
  Future<void> _withShareSource(
    Future<void> Function(P2pService, PeerEntry, VaultStorage, String name)
    use, {
    bool quiet = false,
  }) async {
    final registry = vaultRegistry;
    final source = registry?.active.shareSource;
    if (registry == null || source == null) return;
    final entry = registry.active;
    final name = ownerName(workspace.shareSpace, source);
    await _shareTurns.run(
      () async {
        await home.startP2p(force: true, shown: !quiet);
        final service = home.p2pService;
        if (service != null && service.running) {
          await use(service, source, entry.storage, name);
        } else if (context.mounted && !quiet) {
          showSnack(context, service?.unavailable ?? kDeviceSyncOff);
        }
      },
      idle: () async {
        if (registry.active.id == entry.id &&
            registry.active.peers.isEmpty &&
            registry.active.shareRecipients.isEmpty) {
          await home.stopP2p();
        }
      },
    );
  }

  /// Shared space -> Send pictures or recordings: picks files and sends them to
  /// the owner's device, whose AI reads them (decision 0059); the notes arrive
  /// with a later "Check for updates".
  Future<void> _sendShareScreenshots() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: dropPickExtensions,
    );
    if (picked.isEmpty || !context.mounted) return;
    await _withShareSource((service, source, _, name) async {
      String message;
      home.magicFeedback('Sending ${picked.length} to $name…');
      try {
        final files = [
          for (final file in picked)
            await pictureToSend(file.name, await file.readAsBytes()),
        ];
        final sent = await service.sendShareDrops(source, files);
        message = screenshotsSentText(sent, files.length, name);
      } on Exception catch (error) {
        debugPrint('Send files: $error');
        message = notSentText(error, picked.length, name);
      }
      if (context.mounted) showSnack(context, message);
    });
  }

  /// Shared space -> Send new screenshots: asks for photo access when turned
  /// on, and starts from now so older screenshots never leave the phone.
  Future<bool> _setSendNewScreenshots(VaultStorage space, bool on) async {
    if (on && !await const ScreenshotsSource().requestAccess()) {
      if (context.mounted) {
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
  Future<void> openSharedFile() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (!await saveToLeave()) return;
    final picked = await FilePicker.pickFiles();
    final path = picked.isEmpty ? null : picked.single.path;
    if (path == null || !mounted) return;
    await openSharedBytes(await File(path).readAsBytes());
  }

  /// Whether the file is dealt with: opened, or not one that can be. False
  /// when it may work later; [later] is told when its Try again worked.
  Future<bool> openSharedBytes(Uint8List bytes, {VoidCallback? later}) async {
    final registry = vaultRegistry;
    if (registry == null) return false;
    final group = peekGroupBundle(bytes);
    if (group != null) {
      return home.openGroupBytes(registry, bytes, group, later: later);
    }
    // A `.anthorumreview` coming back from a reader goes into the open vault.
    final ReviewPackageContents review;
    try {
      review = parseReviewPackage(bytes);
    } on FormatException {
      return _openShareBytes(registry, bytes, later);
    }
    return _installReviewBytes(review, later);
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
    if (!context.mounted) return;
    final name = (await home.askText(
      'Your name, shown to ${space.owner.isEmpty ? 'the sender' : space.owner}',
      initialValue: saved,
    ))?.trim();
    if (name == null || name.isEmpty || !context.mounted) return;
    try {
      await v.storage.createDirectory('mine');
      await v.storage.writeText(namePath, jsonEncode({'name': name}));
      final package = await buildReviewPackage(
        v.storage,
        reviewer: name,
        reviewerId: reviewerIdFromName(name),
        builtAt: DateTime.now(),
      );
      if (!context.mounted) return;
      await home.shareFileBytes(
        '${space.name} review',
        package.zip,
        extension: 'anthorumreview',
        mimeType: 'application/octet-stream',
      );
    } catch (error) {
      if (context.mounted) showShareError(context, 'send the review', error);
    }
  }

  /// Owner: installs a reader's review beside the shared notes.
  Future<bool> _installReviewBytes(
    ReviewPackageContents review,
    VoidCallback? later,
  ) async {
    final v = vault;
    if (v == null) return false;
    if (workspace.shareSpace != null) {
      showSnack(context, 'Open your own vault to add a review');
      return false;
    }
    try {
      final result = await installReview(
        v.storage,
        review,
        ownerId: await ensureShareOwnerId(v.storage),
      );
      if (!context.mounted) return true;
      unawaited(workspace.refreshIndex(always: true));
      showSnack(
        context,
        'Review from ${review.reviewer}: ${result.annotations} '
        '${result.annotations == 1 ? 'mark' : 'marks'} in '
        '${result.written.length} ${result.written.length == 1 ? 'page' : 'pages'}',
      );
      return true;
    } catch (error) {
      if (context.mounted) {
        showShareError(
          context,
          'add the review',
          error,
          // The phone gives a shared file once.
          retry: () => unawaited(
            _installReviewBytes(review, later).then((done) {
              if (done) later?.call();
            }),
          ),
        );
      }
      // Refused for good: asking again would not help.
      return error is StateError || error is FormatException;
    }
  }

  Future<bool> _openShareBytes(
    VaultRegistry registry,
    Uint8List bytes,
    VoidCallback? later,
  ) async {
    SharePackageContents? contents;
    String? passphrase;
    var wrong = false;
    while (contents == null) {
      try {
        contents = await readShareFile(bytes, passphrase: passphrase);
      } on AgeNoMatch catch (error) {
        if (!context.mounted) return false;
        if (!error.needsPassphrase) {
          showSnack(context, 'This share is locked to other devices');
          return true;
        }
        passphrase = await showDialog<String>(
          context: context,
          builder: (context) => OpenSharePassphraseDialog(wrong: wrong),
        );
        if (passphrase == null) return true;
        wrong = true;
      } on FormatException catch (error) {
        if (context.mounted) {
          showSnack(context, 'Not a share file: ${error.message}');
        }
        return true;
      }
    }
    try {
      final opened = await openSharedPackage(registry, contents);
      if (!context.mounted) return true;
      await registry.select(opened.entry);
      await home.openVault(opened.entry);
      if (!context.mounted || workspace.entry?.id != opened.entry.id) {
        return true;
      }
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
        if (board != null && context.mounted) {
          home.openBoardScreen(context, board);
        }
      } else if (open != null) {
        await openPath(open);
      }
      return true;
    } catch (error) {
      if (context.mounted) {
        showShareError(
          context,
          'open the share',
          error,
          // The phone gives a shared file once.
          retry: () => unawaited(
            _openShareBytes(registry, bytes, later).then((done) {
              if (done) later?.call();
            }),
          ),
        );
      }
      // Refused for good: asking again would not help.
      return error is StateError || error is FormatException;
    }
  }
}
