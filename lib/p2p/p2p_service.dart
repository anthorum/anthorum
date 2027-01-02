import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupSide,
        commentersOf,
        groupDeviceId,
        groupSideOf,
        groupSpacePath,
        isCommentPath,
        listShareRecords,
        readDropResults,
        saveDrop,
        settleGroupRoles,
        shareReadsScreenshots;
import 'package:typst_flutter/typst_flutter.dart' as native;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/http_limits.dart';
import '../live/live_link.dart';
import '../nextcloud_sync.dart';
import '../sync_review.dart' show dropSyncReview, savePutBack;
import '../vault.dart';
import '../vault_id.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'bluetooth_sync.dart';
import 'live_share.dart';
import 'p2p_node.dart';
import 'pair_hello.dart';
import 'pairing_code.dart';
import 'partial_files.dart';
import 'pair_secrets.dart';
import 'peer_entry.dart';
import 'reader_guard.dart';
import 'serial_runner.dart';
import 'sync_confirm.dart';
import 'sync_files.dart';
import 'sync_history.dart';
import 'vault_dav_server.dart';

/// P2P sync for one vault (the open one, or a closed one syncing in the
/// background): serves it to paired devices through the iroh
/// tunnel and syncs with each of them through the ordinary engine.
///
/// For each pair one side syncs and the other only serves, so a pair keeps a
/// single set of cursors: the device with the smaller node id syncs. The other
/// pokes it (`POST /tylog-notify`) after a local write, so its edits still
/// travel within seconds.
///
/// Both sides derive the pair's DAV password from the pairing code they both
/// saw; it is kept in the OS keystore, per vault and peer.
class P2pService extends ChangeNotifier implements P2pVaultHost {
  P2pService({
    required this.vaultId,
    required this.vault,
    required this.peers,
    required this.savePeers,
    required this.syncPeer,
    this.onPeerWrote,
    this.onPeerAsked,
    this.recipients,
    this.saveRecipients,
    this.sharePackage,
    this.onOffer,
    this.onUnpaired,
    this.onBigFile,
    this.isPaused,
    this.isHeld,
    this.onConnected,
    this.reviewCount,
    P2pNode? node,
    Future<native.PairedPeer> Function(String code)? pairNative,
  }) : node = node ?? P2pNode.instance,
       _pairNative = pairNative ?? (node ?? P2pNode.instance).pair;

  final Future<native.PairedPeer> Function(String code) _pairNative;

  /// Said to the device that used a code the other one no longer accepts.
  static const staleCode =
      'That code no longer works. Open Share on the other device and scan the '
      'new code.';

  /// Said when the device that showed the code does not answer.
  static const noAnswer =
      'The other device did not answer. Open Share on it, keep that page open '
      'and scan the new code.';

  /// How long the other device gets to answer: the node itself waits half a
  /// minute.
  @visibleForTesting
  static Duration pairWait = const Duration(seconds: 20);

  /// How long after pairing a refusal only means that the other device is
  /// still saving it, and how often and how far apart it is asked again.
  static const freshPairing = Duration(seconds: 30);
  static const helloTries = 10;
  @visibleForTesting
  static Duration helloWait = const Duration(seconds: 1);

  /// Said where something needs device sync and it does not run.
  static const p2pOff =
      'Direct device sync is off. Turn it on in Settings > Devices.';

  /// The app's iroh node, shared by every vault's service.
  final P2pNode node;

  @override
  final String vaultId;
  final Vault vault;

  /// The vault's paired peers, read fresh each time (the registry owns them).
  final List<PeerEntry> Function() peers;
  final Future<void> Function(List<PeerEntry> peers) savePeers;

  /// Runs one sync of [vault] against a peer's config, through the workspace
  /// (`syncNow(configOverride: ...)`), so progress, conflicts and the index
  /// update exactly as for Nextcloud. True when it succeeded.
  final Future<bool> Function(NextcloudConfig config) syncPeer;

  /// A peer wrote [path] into this vault: rescan it.
  final void Function(String path)? onPeerWrote;

  /// A peer asked this device to sync with it now.
  final void Function(String peerId)? onPeerAsked;

  /// A paused device: not let through the tunnel and not synced with.
  final bool Function(String peerId)? isPaused;

  /// Sync waits for another network or its time (`SyncWhen`): like a pause in
  /// both directions, or the other device would go on fetching.
  final bool Function()? isHeld;

  /// A person connected [peerId] with a code: an old pause of it ends, which
  /// would stop the sync without a word.
  final Future<void> Function(String peerId)? onConnected;

  /// How many changes of a sync with [peerId] wait here for a person's yes.
  final int Function(String peerId)? reviewCount;

  /// Whether the person paused [peerId] on this device.
  bool paused(String peerId) => _paused(peerId);

  bool _paused(String peerId) => isPaused?.call(peerId) ?? false;

  bool _rests(String peerId) => _paused(peerId) || (isHeld?.call() ?? false);

  /// Devices that fetch this vault's live shares (docs/sharing.md); they get
  /// their share packages and nothing else.
  final List<PeerEntry> Function()? recipients;
  final Future<void> Function(List<PeerEntry> recipients)? saveRecipients;

  /// The package of a live share to serve, rebuilt when its notes changed.
  final Future<LivePackage?> Function(String shareId)? sharePackage;

  /// A paired device offered this one another vault (SO.2).
  final FutureOr<void> Function(String from, VaultOffer offer)? onOffer;

  /// The first big file with a paired device is on its way, or the last one
  /// is no longer.
  final void Function(bool moving)? onBigFile;

  /// A paired device removed this one; this vault has already forgotten it.
  final void Function(String peerId, String name)? onUnpaired;

  List<PeerEntry> _recipients() => recipients?.call() ?? const [];

  /// A paired phone came near over Bluetooth.
  StreamSubscription<String>? _linked;

  VaultDavServer? _server;
  String? _nodeId;

  /// Live messages with this vault's paired devices.
  late final LiveLink live = LiveLink(
    selfId: () => _nodeId,
    allowed: _livePeer,
    // ponytail: reads the list for each change typed there; keep the answer
    // for a moment if that ever shows on a slow folder.
    mayEdit: (peerId) async => !await peerOnlyReads(vault.storage, peerId),
  );
  Future<void>? _dialing;

  /// Raised by [liveDisconnect], so a dial still under way is dropped.
  int _liveEpoch = 0;
  final _secrets = <String, String>{};
  final _shareSecrets = <String, String>{};

  /// The live share each open invite code is for.
  final _codeShares = <String, String>{};
  final _servedTimers = <String, Timer>{};

  /// Devices with a big file on its way to or from here: how many move now,
  /// and the wait for the next try after a break.
  final _bigFiles = <String, ({int moving, Timer? wait})>{};

  /// How long a device whose line broke in a big file still counts as busy
  /// with it: it tries again well before that.
  @visibleForTesting
  static Duration bigFileWait = const Duration(minutes: 1);

  /// Whether a big file is on its way between here and [peerId]. The rest of
  /// the line may be too slow to answer meanwhile.
  bool movesBigFile(String peerId) => _bigFiles.containsKey(peerId);

  /// What paired devices changed here, waiting to go into the sync history.
  final _served = <SyncChange>[];
  Timer? _servedHistoryTimer;

  /// Per paired device, the change time of each file it took from here or
  /// wrote here in this run.
  final _exchanged = <String, Map<String, DateTime>>{};

  /// The last sync with each device before this run.
  final _syncedBefore = <String, DateTime?>{};

  /// Open conflicts with a paired device that runs the sync, as it told.
  final _peerConflicts = <String, int>{};
  Map<String, int> get peerConflicts => {
    for (final peer in peers())
      if (_peerConflicts[peer.nodeId] case final count? when count > 0)
        peer.nodeId: count,
  };

  /// Changes that wait for a yes on a paired device that runs the sync.
  final _peerReviews = <String, int>{};
  Map<String, int> get peerReviews => {
    for (final peer in peers())
      if (_peerReviews[peer.nodeId] case final count? when count > 0)
        peer.nodeId: count,
  };

  /// The conflicts and reviews last told to each device this one leads.
  final _toldConflicts = <String, (int, int)>{};

  /// The run each device that leads has begun here.
  final _runs = <String, _ServedRun>{};

  /// What a device that leads was asked to fetch and has not yet: the call
  /// takes it out of the vault's own pending writes.
  final _asked = <String, Set<String>>{};

  Set<String> _pendingFor(String peerId) => {
    ...vault.pendingSyncWritesFor(peerId),
    ...?_asked[peerId],
  };

  static const _deletedPath = '.anthorum/deleted_waiting.json';
  String _deletedKept = '{}';

  /// Keeps which pages deleted here a device that leads has not heard of yet:
  /// after a restart nothing else says that they were there. A page that was
  /// written shows by its date.
  Future<void> _keepDeleted() async {
    try {
      final deleted = <String, List<String>>{};
      for (final peer in peers()) {
        if (_leads(peer.nodeId)) continue;
        final gone = [
          for (final path in _pendingFor(peer.nodeId))
            if (_ofPerson(path) && !await vault.storage.exists(path)) path,
        ]..sort();
        if (gone.isNotEmpty) deleted[peer.nodeId] = gone;
      }
      final text = jsonEncode(deleted);
      if (text == _deletedKept) return;
      await vault.storage.writeText(_deletedPath, text);
      _deletedKept = text;
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('keep deletions', error, stack));
    }
  }

  Future<void> _readDeleted() async {
    try {
      if (!await vault.storage.exists(_deletedPath)) return;
      final text = await vault.storage.readText(_deletedPath);
      for (final MapEntry(:key, :value)
          in (jsonDecode(text) as Map<String, Object?>).entries) {
        (_asked[key] ??= {}).addAll((value! as List).cast<String>());
      }
      _deletedKept = text;
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('read deletions', error, stack));
    }
  }

  /// Devices whose sync takes no change made here, as this person only reads
  /// the vault. What they write stays with them and waits for nobody.
  final _readsOnly = <String>{};

  /// This person's id, for those of [_readsOnly] that take their comments.
  final _commentsAs = <String, String>{};

  /// Devices a run of this one is under way with.
  final _syncing = <String>{};

  /// Why P2P is off on this device (a build without the native feature), or
  /// null while it runs.
  String? unavailable;

  String? get nodeId => _nodeId;
  bool get running => _nodeId != null;

  @override
  VaultDavServer? get davServer => _server;

  @override
  Iterable<String> get allowedPeers => _allowed();

  /// Start and stop of the one native node, across every service.
  static final _lifecycle = SerialRunner();

  Future<void> start() => _lifecycle.run(_start);

  /// Reads the keys of the connections; [missing]: only those not known yet.
  Future<void> _readSecrets({bool missing = false}) async {
    Future<void> read(Map<String, String> into, String id, String key) async {
      if (missing && (into[id] ?? '').isNotEmpty) return;
      final value = await PairSecrets.read(key) ?? '';
      if (!missing || (into[id] ?? '').isEmpty) into[id] = value;
    }

    for (final peer in peers()) {
      await read(_secrets, peer.nodeId, _secretKey(peer.nodeId));
    }
    for (final recipient in _recipients()) {
      final id = recipient.nodeId;
      await read(_shareSecrets, id, _shareSecretKey(id));
    }
  }

  Future<void>? _readingSecrets;

  /// The password store can be opened after the start: a key that it did not
  /// give then is asked for again when it is needed.
  Future<void> _missingSecrets() => _readingSecrets ??= _readSecrets(
    missing: true,
  ).whenComplete(() => _readingSecrets = null);

  Future<void> _start() async {
    if (running) return;
    for (final peer in peers()) {
      _syncedBefore[peer.nodeId] ??= peer.lastSyncAt;
    }
    await _readSecrets();
    await _readDeleted();
    final server = VaultDavServer(
      storage: vault.storage,
      generation: vault.writeGeneration,
      shareAccess: _shareAccess,
      sharePackage: (id) async {
        final package =
            await (sharePackage?.call(id) ??
                readLivePackage(vault.storage, id));
        return package == null
            ? null
            : (version: package.version, bytes: package.bytes);
      },
      // Family AI (decision 0059): screenshots of a share's recipients
      // wait in the synced vault for the machine with the AI server.
      onDrop: (share, user, name, bytes) async {
        final records = await listShareRecords(vault.storage);
        final record = records.where((r) => r.id == share).firstOrNull;
        if (record == null || !shareReadsScreenshots(record.extra)) {
          return false;
        }
        final path = await saveDrop(
          vault.storage,
          share: share,
          recipient: user,
          name: name,
          bytes: bytes,
        );
        if (path != null) {
          // Marked like a peer's write, so it syncs on to the AI machine.
          _written(path);
        }
        return path != null;
      },
      dropResults: (share, user) =>
          readDropResults(vault.storage, share: share, recipient: user),
      authorize: (user, password) {
        final expected = _secrets[user];
        final shareExpected = _shareSecrets[user];
        final ok =
            (expected != null &&
                expected.isNotEmpty &&
                constantTimeEquals(password, expected)) ||
            (shareExpected != null &&
                shareExpected.isNotEmpty &&
                constantTimeEquals(password, shareExpected));
        // The serving side has no sync of its own to finish: a peer's
        // requests are its sign of life, recorded once they settle.
        if (ok) _servedSoon(user);
        if (!ok && (expected == '' || shareExpected == '')) {
          unawaited(_missingSecrets());
        }
        return ok;
      },
      mayWrite: (user, path) => peerMayChange(vault.storage, user, path),
      mayPutPeople: (user, bytes) => mayPutPeople(
        vault.storage,
        user,
        bytes,
        onKept: () => _written(groupSpacePath),
      ),
      onWritten: _written,
      onServed: _recordServed,
      onExchanged: _recordExchanged,
      onBigFile: _bigFileMoved,
      onConflicts: (from, count, review) {
        if (!peers().any((peer) => peer.nodeId == from)) return;
        if ((_peerConflicts[from] ?? 0) == count &&
            (_peerReviews[from] ?? 0) == review) {
          return;
        }
        _peerConflicts[from] = count;
        _peerReviews[from] = review;
        notifyListeners();
      },
      onListed: (from) {
        // It syncs and did not say so first: an older version, which can't
        // confirm. One that can says so again with its next run.
        if (_runs.containsKey(from) || _confirmed.contains(from)) return;
        unawaited(_update(from, (peer) => peer.copyWith(confirms: false)));
      },
      onConfirm: _confirmRun,
      onOffer: (from, json) async {
        final offer = VaultOffer.fromJson(json);
        if (offer != null) await onOffer?.call(from, offer);
      },
      onUnpair: (from) {
        final peer = peers().where((p) => p.nodeId == from).firstOrNull;
        if (peer == null) return;
        // After the answer is out: forgetting the peer closes its port.
        Timer(const Duration(seconds: 1), () async {
          await removePeer(from);
          onUnpaired?.call(from, peer.name);
        });
      },
      // The question after pairing is no sync: it must not show as one.
      onHello: (from) => _servedTimers.remove(from)?.cancel(),
      onNotify: () {
        // The tunnel hides which peer asked; sync every peer we lead.
        for (final peer in peers()) {
          if (_leads(peer.nodeId)) onPeerAsked?.call(peer.nodeId);
        }
      },
      onLive: (from, socket) {
        if (running && _livePeer(from)) {
          live.attach(from, socket);
        } else {
          unawaited(socket.close());
        }
      },
    );
    _server = server;
    _nodeId = await node.attach(this);
    unavailable = node.unavailable;
    if (_nodeId == null) {
      await node.detach(this);
      _server = null;
    } else {
      _linked ??= BluetoothSync.instance.linked.listen((peerId) {
        if (running && peers().any((peer) => peer.nodeId == peerId)) {
          unawaited(_pass(peerId));
        }
      });
    }
    notifyListeners();
  }

  Future<void> stop() => _lifecycle.run(_stop);

  Future<void> _stop() async {
    for (final timer in _servedTimers.values) {
      timer.cancel();
    }
    _servedTimers.clear();
    _bigFiles.keys.toList().forEach(_bigFileGone);
    liveDisconnect();
    unawaited(_linked?.cancel());
    _linked = null;
    if (running) await _keepDeleted();
    _nodeId = null;
    _server = null;
    await node.detach(this);
    await _writeServed();
    notifyListeners();
  }

  void _recordExchanged(
    String user,
    String path,
    DateTime? modified, {
    required bool fetched,
  }) {
    final known = _exchanged[user] ??= {};
    final run = _runs[user];
    final before = run?.fetched[path] ?? known[path] ?? _syncedBefore[user];
    run?.moved = true;
    if (fetched && run != null) {
      // It has the file for certain only when it ends the run.
      run.fetched[path] = modified ?? DateTime.now().toUtc();
    } else {
      known[path] = modified ?? DateTime.now().toUtc();
    }
    if (!fetched) {
      // Its own change is nothing to send back to it.
      vault.clearPendingSyncWrites([path], remote: user);
      _asked[user]?.remove(path);
    }
    // A file fetched again without a change (its sync record was lost, or
    // this app restarted) was not sent.
    if (fetched &&
        modified != null &&
        (before == null || modified.isAfter(before))) {
      _recordServed(user, path, SyncChangeKind.changed, incoming: false);
    }
  }

  /// The files each device this one leads has had, for [waitingFor]. A device
  /// that leads keeps that record itself.
  Future<Map<String, Map<String, int?>>> knownFiles() async {
    final known = <String, Map<String, int?>>{};
    for (final peer in peers()) {
      final id = peer.nodeId;
      final side = await groupSideOf(vault.storage, id);
      side == GroupSide.mineReads || side == GroupSide.neither
          ? _readsOnly.add(id)
          : _readsOnly.remove(id);
      final mine = (await commentersOf(vault.storage, id)).mine;
      mine == null ? _commentsAs.remove(id) : _commentsAs[id] = mine;
      if (_leads(id)) {
        known[id] = await NextcloudSync(_peerConfig(id)).syncedTimes(vault);
      }
    }
    return known;
  }

  /// What [peerId] has not taken yet; [files] is [listSyncFiles] of the vault
  /// and [known] what [knownFiles] says of that device.
  Set<String> waitingFor(
    String peerId,
    List<SyncFile>? files, {
    Map<String, int?> known = const {},
  }) {
    final reads = _readsOnly.contains(peerId);
    final commenter = _commentsAs[peerId];
    if (reads && commenter == null) return const {};
    final waiting = filesWaiting(
      files,
      known: known,
      lastSync: switch (peers().where((p) => p.nodeId == peerId).firstOrNull) {
        null => null,
        PeerEntry(confirms: true, :final coversTo?) => coversTo,
        final peer => peer.lastSyncAt,
      },
      pending: _pendingFor(peerId),
      exchanged: _exchanged[peerId] ?? const {},
    );
    return reads
        ? {...waiting.where((path) => isCommentPath(commenter!, path))}
        : waiting;
  }

  void _recordServed(
    String user,
    String path,
    SyncChangeKind kind, {
    bool incoming = true,
  }) {
    _served.add(
      SyncChange(
        at: DateTime.now().toUtc(),
        path: path,
        kind: kind,
        incoming: incoming,
        remote: user,
      ),
    );
    _servedHistoryTimer?.cancel();
    _servedHistoryTimer = Timer(
      const Duration(seconds: 2),
      () => unawaited(_writeServed()),
    );
  }

  Future<void> _writeServed() {
    _servedHistoryTimer?.cancel();
    _servedHistoryTimer = null;
    final changes = List.of(_served);
    _served.clear();
    return appendSyncHistory(vault, changes);
  }

  /// A one-time code for another device to enter (10 minutes, single use).
  Future<String> pairingCode() => node.pairingCode(this);

  /// Stops [code] from [pairingCode]: the page that showed it closed.
  void retireCode(String code) => node.retireCode(code);

  /// An answer that comes after [pairWait].
  Future<void>? _lateAnswer;

  /// Ends with the last [pair], a late answer included. The other device lists
  /// this one as soon as it took the code, so closing before that leaves a
  /// connection that only the other one knows.
  Future<void> get pairingEnds => _pairing;
  Future<void> _pairing = Future.value();

  /// Pairs with the device that showed [code] (a node code, or one that
  /// also names the vault: [PairingCode]). Throws when that device does not
  /// let this one in, and leaves things as they were.
  Future<PeerEntry> pair(String code) {
    final pairing = _pair(code);
    _pairing = pairing.then<void>((_) {}, onError: (_) => _lateAnswer);
    return pairing;
  }

  Future<PeerEntry> _pair(String code) async {
    _lateAnswer = null;
    final node = PairingCode.parse(code).node;
    final answer = _pairNative(node);
    final native.PairedPeer peer;
    try {
      peer = await answer.timeout(pairWait);
    } on TimeoutException {
      // A slow line can still get there, and then the other device lists this
      // one: it is connected here too, as if it had answered in time.
      unawaited(
        _lateAnswer = answer
            .then<void>((late) async {
              if (running) await _letInPeer(late, node);
            })
            .catchError((Object error, StackTrace stack) {
              unawaited(
                AppLog.instance?.record(
                  'connect, after the limit',
                  error,
                  stack,
                ),
              );
            }),
      );
      throw const native.PeerError(
        kind: native.PeerErrorKind.timeout,
        message: noAnswer,
      );
    } on native.PeerError catch (error) {
      throw native.PeerError(kind: error.kind, message: _plain(error));
    }
    return _letInPeer(peer, node);
  }

  /// What to tell the person about [error] from the node.
  static String _plain(native.PeerError error) => switch (error.kind) {
    native.PeerErrorKind.timeout ||
    native.PeerErrorKind.unreachable => noAnswer,
    native.PeerErrorKind.pairingRefused
        when error.message.contains('own code') =>
      'That is the code of this device. Scan the code on the other one.',
    native.PeerErrorKind.pairingRefused
        when error.message.contains('Not an Anthorum') =>
      'This is not a code from Anthorum',
    native.PeerErrorKind.pairingRefused => staleCode,
    _ => error.message,
  };

  /// Saves [peer], which took the code of [node], once it lets this device in.
  Future<PeerEntry> _letInPeer(native.PairedPeer peer, String node) async {
    final before = peers().where((p) => p.nodeId == peer.nodeId).firstOrNull;
    final secretBefore = before == null
        ? null
        : await PairSecrets.read(_secretKey(peer.nodeId));
    // What both have in common is forgotten for a new pairing; a refused one
    // must leave it, or deleted pages come back and edits ask as conflicts.
    final record = _peerConfig(peer.nodeId).syncStatePath;
    final recordBefore = before != null && await vault.storage.exists(record)
        ? await vault.storage.readBytes(record)
        : null;
    final askedBefore = _asked[peer.nodeId];
    final entry = await _addPeer(peer.nodeId, peer.name, _secretFor(node));
    // Its side saves at the same time, so a first "no" means little. No
    // answer at all is no "no": the next sync asks again.
    if (running && await _letIn(peer.nodeId) == false) {
      if (before == null) {
        await removePeer(peer.nodeId);
      } else {
        // First: once the pairing works again a sync may start, and without
        // the record it brings back what was deleted.
        if (recordBefore != null) {
          await vault.storage.writeBytes(record, recordBefore);
        }
        await PairSecrets.write(_secretKey(peer.nodeId), secretBefore ?? '');
        _secrets[peer.nodeId] = secretBefore ?? '';
        if (askedBefore != null) {
          (_asked[peer.nodeId] ??= {}).addAll(askedBefore);
        }
        await savePeers([
          for (final p in peers()) p.nodeId == peer.nodeId ? before : p,
        ]);
        notifyListeners();
      }
      throw const native.PeerError(
        kind: native.PeerErrorKind.pairingRefused,
        message: staleCode,
      );
    }
    await _connected(peer.nodeId);
    return entry;
  }

  Future<void> _connected(String peerId) async {
    if (!_paused(peerId)) return;
    await onConnected?.call(peerId);
    if (running) node.refreshAllowed();
    notifyListeners();
  }

  /// Asks [peerId] up to [helloTries] times whether it lets this device in;
  /// only this device's own question is repeated.
  Future<bool?> _letIn(String peerId) async {
    final since = Stopwatch()..start();
    bool? answer;
    for (var i = 0; i < helloTries && since.elapsed < freshPairing; i++) {
      if (i > 0) await Future<void>.delayed(helloWait);
      answer = await _hello(peerId);
      if (answer == true) break;
    }
    return answer;
  }

  Future<bool?> _hello(String peerId) async {
    try {
      return await sayHello(await peerConfig(peerId), probeTimeout);
    } on native.PeerError {
      return null;
    }
  }

  bool _justPaired(String peerId) => peers().any(
    (p) =>
        p.nodeId == peerId &&
        DateTime.now().toUtc().difference(p.pairedAt) < freshPairing,
  );

  @override
  Future<void> paired(native.PairedPeer peer) async {
    final code = peer.code;
    final share = _codeShares.remove(code);
    if (share != null) {
      await _addRecipient(peer.nodeId, peer.name, share, _secretFor(code));
    } else {
      await _addPeer(peer.nodeId, peer.name, _secretFor(code));
      await _connected(peer.nodeId);
    }
  }

  /// Node ids allowed to connect: paired devices and share recipients.
  List<String> _allowed() => {
    for (final peer in peers())
      if (!_rests(peer.nodeId)) peer.nodeId,
    for (final recipient in _recipients())
      if (!_rests(recipient.nodeId)) recipient.nodeId,
  }.toList();

  /// Null for a device paired with the vault (it may sync everything), the
  /// fetchable share ids for a recipient, and an empty set for anyone else.
  Set<String>? _shareAccess(String user) {
    if (peers().any((peer) => peer.nodeId == user)) return null;
    for (final recipient in _recipients()) {
      if (recipient.nodeId == user) return recipient.shares.toSet();
    }
    return const {};
  }

  /// A one-time code that invites a device to live updates of [shareId]:
  /// it fetches that share's packages and reaches nothing else.
  Future<String> shareInviteCode(String shareId) async {
    final code = await pairingCode();
    _codeShares[code] = shareId;
    return code;
  }

  Future<void> _addRecipient(
    String id,
    String name,
    String shareId,
    String secret,
  ) async {
    final save = saveRecipients;
    if (save == null) return;
    await PairSecrets.write(_shareSecretKey(id), secret);
    _shareSecrets[id] = secret;
    final existing = _recipients().where((r) => r.nodeId == id).firstOrNull;
    final entry = existing == null
        ? PeerEntry(
            nodeId: id,
            name: name,
            pairedAt: DateTime.now().toUtc(),
            shares: [shareId],
          )
        : existing.copyWith(
            name: name,
            shares: {...existing.shares, shareId}.toList(),
          );
    await save([
      for (final recipient in _recipients())
        if (recipient.nodeId != id) recipient,
      entry,
    ]);
    if (running) node.refreshAllowed();
    notifyListeners();
  }

  /// Stops sending [shareId] to [id]; a recipient left with no share is
  /// removed and its secret forgotten.
  Future<void> removeRecipient(String id, {String? shareId}) async {
    final save = saveRecipients;
    if (save == null) return;
    final kept = <PeerEntry>[];
    for (final recipient in _recipients()) {
      if (recipient.nodeId != id) {
        kept.add(recipient);
        continue;
      }
      final shares = shareId == null
          ? const <String>[]
          : [
              for (final share in recipient.shares)
                if (share != shareId) share,
            ];
      if (shares.isNotEmpty) kept.add(recipient.copyWith(shares: shares));
    }
    await save(kept);
    if (!kept.any((recipient) => recipient.nodeId == id)) {
      await PairSecrets.delete(_shareSecretKey(id));
      _shareSecrets.remove(id);
    }
    if (running) node.refreshAllowed();
    notifyListeners();
  }

  /// On a shared space: joins the owner's live updates with the code the
  /// owner's device showed. The owner is not a sync peer of this space.
  Future<PeerEntry> joinShare(String code) async {
    final node = PairingCode.parse(code).node;
    final peer = await native.p2pPair(node);
    await PairSecrets.write(_shareSecretKey(peer.nodeId), _secretFor(node));
    return PeerEntry(
      nodeId: peer.nodeId,
      name: peer.name,
      pairedAt: DateTime.now().toUtc(),
    );
  }

  /// On a shared space: fetches and installs a newer version from [source],
  /// the owner's device.
  Future<LiveShareFetch> fetchShare(PeerEntry source) async {
    final id = _nodeId;
    if (id == null) {
      return const LiveShareFetch(LiveShareStatus.unavailable, error: p2pOff);
    }
    final secret = await PairSecrets.read(_shareSecretKey(source.nodeId));
    if (secret == null || secret.isEmpty) {
      return const LiveShareFetch(
        LiveShareStatus.unavailable,
        error: 'Not joined to live updates',
      );
    }
    try {
      final port = await node.openPort(source.nodeId);
      return await fetchLiveShare(
        space: vault.storage,
        baseUrl: 'http://127.0.0.1:$port',
        user: id,
        password: secret,
      );
    } on native.PeerError catch (error) {
      return LiveShareFetch(LiveShareStatus.unavailable, error: error.message);
    }
  }

  /// On a shared space: the port and credentials for the owner's device,
  /// or an error message.
  Future<(String baseUrl, String user, String password)?> _shareLink(
    PeerEntry source,
  ) async {
    final id = _nodeId;
    if (id == null) return null;
    final secret = await PairSecrets.read(_shareSecretKey(source.nodeId));
    if (secret == null || secret.isEmpty) return null;
    final port = await node.openPort(source.nodeId);
    return ('http://127.0.0.1:$port', id, secret);
  }

  /// On a shared space: sends screenshots to the owner's device for its AI
  /// (decision 0059). Throws a message when it cannot.
  Future<int> sendShareDrops(
    PeerEntry source,
    List<(String, Uint8List)> files,
  ) async {
    final link = await _shareLink(source);
    if (link == null) throw const DropRefused('Not joined to live updates');
    return sendLiveShareDrops(
      space: vault.storage,
      baseUrl: link.$1,
      user: link.$2,
      password: link.$3,
      files: files,
    );
  }

  /// On a shared space: brings in notes the owner's AI finished; null when
  /// the owner's device did not give them.
  Future<List<String>?> fetchShareDropResults(PeerEntry source) async {
    try {
      final link = await _shareLink(source);
      if (link == null) return null;
      return await fetchLiveShareDropResults(
        space: vault.storage,
        baseUrl: link.$1,
        user: link.$2,
        password: link.$3,
      );
    } on native.PeerError {
      return null;
    }
  }

  Future<PeerEntry> _addPeer(String id, String name, String secret) async {
    // Paired again without being removed first: it can hold another vault now,
    // and what the old one had in common would call its pages newer than ours.
    await forgetSyncState(vault.storage, id);
    await PartialFiles.removeAllOf(id);
    _exchanged.remove(id);
    _peerConflicts.remove(id);
    _peerReviews.remove(id);
    _runs.remove(id);
    _asked.remove(id);
    _confirmed.remove(id);
    await PairSecrets.write(_secretKey(id), secret);
    _secrets[id] = secret;
    final entry = PeerEntry(
      nodeId: id,
      name: name,
      pairedAt: DateTime.now().toUtc(),
    );
    await savePeers([
      for (final peer in peers())
        if (peer.nodeId != id) peer,
      entry,
    ]);
    node.refreshAllowed();
    notifyListeners();
    return entry;
  }

  /// Re-reads the pair secrets after another part of the app added a device
  /// to this vault (a vault given to a tag), and lets it through the tunnel.
  Future<void> refreshPeers() async {
    for (final peer in peers()) {
      _secrets[peer.nodeId] =
          await PairSecrets.read(_secretKey(peer.nodeId)) ?? '';
    }
    if (running) node.refreshAllowed();
    notifyListeners();
  }

  /// Stores the pair secret of [peerId] for [vaultId], for a pairing made
  /// without a code (a vault given or accepted over an existing pairing).
  static Future<void> saveSecret(
    String vaultId,
    String peerId,
    String secret,
  ) => PairSecrets.write('p2p-dav-$vaultId-$peerId', secret);

  static Future<void> forgetSecret(String vaultId, String peerId) =>
      PairSecrets.delete('p2p-dav-$vaultId-$peerId');

  /// Keeps an offer's secret until the offer is answered.
  static Future<void> holdOfferSecret(PendingVaultOffer offer, String secret) =>
      PairSecrets.write(offer.secretKey, secret);

  static Future<String?> offerSecret(PendingVaultOffer offer) =>
      PairSecrets.read(offer.secretKey);

  static Future<void> forgetOfferSecret(PendingVaultOffer offer) =>
      PairSecrets.delete(offer.secretKey);

  /// A fresh random pair secret.
  static String newSecret() {
    final random = Random.secure();
    return sha256
        .convert(List.generate(32, (_) => random.nextInt(256)))
        .toString();
  }

  /// Offers [peerId] the vault [vaultName] with [secret], through this
  /// vault's pairing with it. True when the device took the offer in.
  Future<bool> offerVault(
    String peerId, {
    required String vaultName,
    required String secret,
  }) async {
    if (!running || !peers().any((peer) => peer.nodeId == peerId)) {
      return false;
    }
    final config = await peerConfig(peerId);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(
        Uri.parse(config.serverUrl).replace(path: VaultDavServer.offerPath),
      );
      request.headers
        ..set(
          HttpHeaders.authorizationHeader,
          basicAuth(config.username, config.password),
        )
        ..contentType = ContentType.json;
      request.write(
        jsonEncode(VaultOffer(vaultName: vaultName, secret: secret).toJson()),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      await response.drain<void>();
      return response.statusCode == HttpStatus.noContent;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Tells [peerId] that this device removes it, so it drops this device
  /// too instead of listing it as offline forever. Best effort: false when
  /// the device is offline or does not know the call (older versions).
  Future<bool> tellUnpaired(String peerId) async {
    if (!running || !peers().any((peer) => peer.nodeId == peerId)) {
      return false;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final config = await peerConfig(
        peerId,
      ).timeout(const Duration(seconds: 10));
      final request = await client.postUrl(
        Uri.parse(config.serverUrl).replace(path: VaultDavServer.unpairPath),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        basicAuth(config.username, config.password),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      await response.drain<void>();
      return response.statusCode == HttpStatus.noContent;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } on native.PeerError {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  void _written(String path) {
    vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
    onPeerWrote?.call(path);
  }

  Future<void> removePeer(String id) async {
    await savePeers([
      for (final peer in peers())
        if (peer.nodeId != id) peer,
    ]);
    await PairSecrets.delete(_secretKey(id));
    _secrets.remove(id);
    _peerConflicts.remove(id);
    _exchanged.remove(id);
    _bigFileGone(id);
    if (running) {
      node.refreshAllowed();
      await node.releasePort(id);
    }
    await forgetSyncState(vault.storage, id);
    await PartialFiles.removeAllOf(id);
    notifyListeners();
  }

  /// Deletes the record of what [peerId] and this vault had in common, and a
  /// big sync that waits for an answer. Paired
  /// again with a new vault, every file would look deleted there.
  static Future<void> forgetSyncState(
    VaultStorage storage,
    String peerId,
  ) async {
    final state = _peerConfig(peerId).syncStatePath;
    if (await storage.exists(state)) await storage.delete(state);
    await forgetSharedLists(storage, _peerConfig(peerId));
    // Nobody is left to answer for.
    await dropSyncReview(storage, peerId);
    await savePutBack(storage, peerId, const {});
  }

  static NextcloudConfig _peerConfig(String peerId) => NextcloudConfig(
    serverUrl: '',
    username: '',
    password: '',
    kind: 'peer',
    peerId: peerId,
  );

  /// One pass over every paired peer: sync those this device leads, poke the
  /// others when this device has writes they have not seen.
  /// [patient]: as in [syncWith]. [ask] pokes them also without such writes:
  /// for a device that was closed to them until now.
  Future<void> syncAll({bool patient = false, bool ask = false}) async {
    if (!running) return;
    for (final peer in peers()) {
      await _pass(peer.nodeId, patient: patient, ask: ask);
    }
  }

  Future<void> _pass(
    String peerId, {
    bool patient = false,
    bool ask = false,
  }) async {
    if (_rests(peerId)) return;
    try {
      if (_leads(peerId)) {
        await syncWith(peerId, patient: patient);
      } else if (ask || vault.pendingSyncWritesFor(peerId).isNotEmpty) {
        final pending = vault.pendingSyncWritesFor(peerId);
        await _keepDeleted();
        if (await _notify(peerId)) {
          vault.clearPendingSyncWrites(pending, remote: peerId);
          (_asked[peerId] ??= {}).addAll(pending);
        }
      }
    } on native.PeerError {
      // Offline or unreachable: the next pass tries again.
    } on Object catch (error, stack) {
      // One device's fault must not keep the others from their turn.
      unawaited(AppLog.instance?.record('peer-sync', error, stack));
    }
  }

  /// Typing together is turned on on this device (`readLiveOn`). While it is
  /// off no live socket is opened or accepted.
  bool get liveOn => _liveOn;
  bool _liveOn = false;
  set liveOn(bool on) {
    if (on == _liveOn) return;
    _liveOn = on;
    if (!on) liveDisconnect();
  }

  bool _livePeer(String peerId) =>
      _liveOn &&
      !_rests(peerId) &&
      peers().any((peer) => peer.nodeId == peerId);

  /// Opens a live socket to every paired device that has none and is not
  /// paused. Nothing calls this by itself: only an open note does.
  Future<void> liveConnect() => _dialing ??= Future.wait([
    for (final peer in peers())
      if (running &&
          _liveOn &&
          !_rests(peer.nodeId) &&
          !live.connected.contains(peer.nodeId))
        _dial(peer.nodeId, _liveEpoch),
  ]).whenComplete(() => _dialing = null);

  Future<void> _dial(String peerId, int epoch) async {
    try {
      final config = await peerConfig(peerId);
      final connecting = WebSocket.connect(
        Uri.parse(
          config.serverUrl,
        ).replace(scheme: 'ws', path: VaultDavServer.livePath).toString(),
        headers: {
          HttpHeaders.authorizationHeader: basicAuth(
            config.username,
            config.password,
          ),
        },
      );
      final socket = await connecting.timeout(
        probeTimeout,
        onTimeout: () {
          // Close it should it still open later.
          unawaited(connecting.then((late) => late.close(), onError: (_) {}));
          throw TimeoutException('Live link');
        },
      );
      if (epoch == _liveEpoch && running && _livePeer(peerId)) {
        live.attach(peerId, socket, dialed: true);
      } else {
        unawaited(socket.close());
      }
    } on IOException {
      // Offline, or an older version without the route.
    } on TimeoutException {
      // The same.
    } on native.PeerError {
      // The same.
    }
  }

  /// Closes every live socket.
  void liveDisconnect() {
    _liveEpoch++;
    _dialing = null;
    live.disconnect();
  }

  /// Syncs with [peerId]. [patient] waits as long as the tunnel takes to
  /// connect: for who asked for it, and where the next try is minutes away and
  /// would begin with a closed connection again.
  Future<bool> syncWith(String peerId, {bool patient = false}) async {
    if (_rests(peerId)) return false;
    var config = await peerConfig(peerId);
    // A sync against a peer that dropped off the network used to sit for
    // ~49 s on its first request (the loopback port accepts; the tunnel
    // behind it waits). One short probe first keeps the poll loop quick.
    if (!await _reachable(config, patient ? dialTimeout : probeTimeout)) {
      return false;
    }
    if (BluetoothSync.instance.links[peerId] case final link?
        when await node.peerRoute(peerId) == 'bluetooth') {
      config = config.overSlowLine(link.largestFile);
    }
    // A refusal right after pairing is waited out before it shows as an error.
    if (_justPaired(peerId)) await _letIn(peerId);
    // The next pass comes every 20 seconds, also while a long run goes on. It
    // must not begin a second one, which would void the mark of the first.
    if (!_syncing.add(peerId)) return syncPeer(config);
    try {
      return await _run(peerId, config);
    } finally {
      _syncing.remove(peerId);
    }
  }

  Future<bool> _run(String peerId, NextcloudConfig config) async {
    await _nameVault(peerId);
    final began = DateTime.now().toUtc();
    final begin = await sendConfirm(config, {'step': 'begin'});
    final ok = await syncPeer(config);
    if (ok) {
      await _markSynced(peerId);
      await _askToConfirm(peerId, config, began, begin);
    }
    if (ok || (reviewCount?.call(peerId) ?? 0) > 0) {
      unawaited(_tellConflicts(peerId, config));
    }
    return ok;
  }

  /// Why [syncWith] did not reach [peer], for the person who asked for it.
  Future<String> whyNot(PeerEntry peer) async {
    if (_paused(peer.nodeId)) return 'Syncing with ${peer.name} is paused';
    final route = await node.peerRoute(peer.nodeId);
    if (route != 'refused' &&
        route != 'offline' &&
        await _hello(peer.nodeId) == false) {
      return '${peer.name} answers, but not for this box. If the box was '
          'offered to it, accept it there in Settings > Devices. If syncing '
          'of the box is paused there, resume it. If not, connect the two '
          'again with a new code.';
    }
    return switch (route) {
      'refused' =>
        '${peer.name} does not let this device in now. Syncing may be '
            'paused there, or wait for Wi-Fi or its time (Settings > Devices '
            'there). If neither, connect the two again with a new code.',
      'offline' =>
        '${peer.name} can’t be reached. Open Anthorum on both devices, on '
            'one Wi-Fi or with internet.',
      _ =>
        '${peer.name} is connected, but the sync did not finish. Try again '
            'in a moment.',
    };
  }

  /// Gives the vault its id before it first goes to another device. Who only
  /// reads it could not send one.
  Future<void> _nameVault(String peerId) async {
    try {
      final side = await groupSideOf(vault.storage, peerId);
      if (side == GroupSide.both || side == GroupSide.theirsReads) {
        await ensureVaultId(vault.storage);
      }
    } catch (error, stack) {
      // The files still sync without it.
      unawaited(AppLog.instance?.record('name the vault', error, stack));
    }
  }

  /// Ends a run that went through: both devices say "Synced" only once the
  /// other one has answered that it holds the same.
  Future<void> _askToConfirm(
    String peerId,
    NextcloudConfig config,
    DateTime began,
    ConfirmReply begin,
  ) async {
    if (begin.older) {
      return _update(peerId, (peer) => peer.copyWith(confirms: false));
    }
    final mark = begin.answer?['run'];
    if (mark is! String) return;
    final left = vault.leftBySync[peerId]?.where(_ofPerson).length ?? 0;
    final end = await sendConfirm(config, {
      'step': 'end',
      'run': mark,
      'left': left,
      'vault': await readVaultId(vault.storage),
    });
    if (end.answer?['confirmed'] != true) return;
    await _update(peerId, (peer) => _ended(peer, began, left));
  }

  static bool _ofPerson(String path) => !isAppOwnSyncPath(path);

  static PeerEntry _ended(PeerEntry peer, DateTime coversTo, int left) =>
      peer.copyWith(
        confirms: true,
        coversTo: coversTo,
        left: left,
        confirmedAt: left == 0 ? DateTime.now().toUtc() : null,
      );

  /// Devices that began or ended a run with a message since this start.
  final _confirmed = <String>{};

  /// A device that leads begins or ends a run (`VaultDavServer.onConfirm`).
  Future<Map<String, Object?>?> _confirmRun(
    String from,
    Map<String, Object?> message,
  ) async {
    if (!peers().any((peer) => peer.nodeId == from)) return null;
    if (message['step'] == 'begin') {
      final run = _runs[from] = _ServedRun({
        for (final path in _pendingFor(from)) path: vault.writeGeneration(path),
      });
      _confirmed.add(from);
      return {'run': run.mark};
    }
    final run = _runs[from];
    final left = message['left'];
    if (message['step'] != 'end' ||
        run == null ||
        run.mark != message['run'] ||
        left is! int ||
        left < 0 ||
        movesBigFile(from)) {
      return null;
    }
    // Another vault was put in this one's place on one of the two.
    final mine = await readVaultId(vault.storage), theirs = message['vault'];
    if (mine != null && theirs != null && mine != theirs) return null;
    (_exchanged[from] ??= {}).addAll(run.fetched);
    final covered = [
      for (final MapEntry(:key, :value) in run.pending.entries)
        if (vault.writeGeneration(key) == value) key,
    ];
    vault.clearPendingSyncWrites(covered, remote: from);
    _asked[from]?.removeAll(covered);
    await _keepDeleted();
    final coversTo = run.moved ? await _coveredTo(from, run.at) : run.at;
    _runs.remove(from);
    await _update(from, (peer) => _ended(peer, coversTo, left));
    return {'confirmed': true};
  }

  /// Files that came in the run are newer than its beginning, and after a
  /// restart nothing says that [peerId] has them. So the run covers all up to
  /// now, unless something else changed here while it went on.
  Future<DateTime> _coveredTo(String peerId, DateTime began) async {
    final now = DateTime.now().toUtc();
    final changed = filesWaiting(
      await listSyncFiles(vault.storage),
      lastSync: began,
      pending: _pendingFor(peerId),
      exchanged: _exchanged[peerId] ?? const {},
    );
    return changed.isEmpty ? now : began;
  }

  Future<void> _update(
    String peerId,
    PeerEntry Function(PeerEntry peer) change,
  ) async {
    var changed = false;
    final next = [
      for (final peer in peers())
        if (peer.nodeId == peerId) change(peer) else peer,
    ];
    final before = peers();
    for (var i = 0; i < next.length; i++) {
      changed |= jsonEncode(next[i].toJson()) != jsonEncode(before[i].toJson());
    }
    if (!changed) return;
    await savePeers(next);
    notifyListeners();
  }

  /// Tells [peerId] how many conflicts with it wait here, so its screen does
  /// not say that all is synced. Repeated while there are any: a device that
  /// restarted has forgotten. Older versions answer 404.
  Future<void> _tellConflicts(String peerId, NextcloudConfig config) async {
    try {
      final conflicts = await loadSyncConflicts(vault);
      final count = conflicts.where((c) => c.peerId == peerId).length;
      // None is said once too: this app may have restarted since it told of
      // one, and that screen would ask for ever.
      final review = reviewCount?.call(peerId) ?? 0;
      final now = (count, review);
      if (now == (0, 0) && _toldConflicts[peerId] == now) return;
      final told = await _post(
        config,
        VaultDavServer.conflictsPath,
        body: {'count': count, if (review > 0) 'review': review},
      );
      if (told) _toldConflicts[peerId] = now;
    } on Object {
      // Only what the other screen says: the next pass tells it again.
    }
  }

  /// Records a finished exchange with [peerId] and refreshes an open Devices
  /// page, which otherwise kept showing "Not synced yet".
  Future<void> _markSynced(String peerId) async {
    String? route;
    try {
      route = await native.p2pPeerRoute(peerId);
    } catch (_) {
      // The route is a detail; the time is what the page needs.
    }
    await savePeers([
      for (final peer in peers())
        peer.nodeId == peerId
            ? peer.copyWith(
                lastSyncAt: DateTime.now().toUtc(),
                lastRoute: route,
              )
            : peer,
    ]);
    await _tellWhoseDevice();
    notifyListeners();
  }

  /// Puts this device under its person in a shared vault's list, now that the
  /// list has arrived. It changes once; the next sync takes it along.
  Future<void> _tellWhoseDevice() async {
    final self = _nodeId;
    if (self == null) return;
    try {
      await settleGroupRoles(
        vault.storage,
        mark: true,
        device: (id: groupDeviceId(self), name: node.deviceName),
      );
    } catch (error, stack) {
      unawaited(
        AppLog.instance?.record('say whose device this is', error, stack),
      );
    }
  }

  void _servedSoon(String peerId) {
    _servedTimers[peerId]?.cancel();
    _servedTimers[peerId] = Timer(const Duration(seconds: 3), () {
      _servedTimers.remove(peerId);
      // A device this one leads only asks for a sync here, it runs none.
      // Not while a big file is under way: its end says so.
      if (running && !_leads(peerId) && !movesBigFile(peerId)) {
        // An older version never says that it has what it was asked to fetch.
        if (!_confirmed.contains(peerId)) _asked.remove(peerId);
        unawaited(_markSynced(peerId));
      }
    });
  }

  void _bigFileMoved(String peerId, {required bool moving, bool done = false}) {
    final before = _bigFiles[peerId];
    // Removed or stopped in the middle of the file.
    if (!moving && before == null) return;
    before?.wait?.cancel();
    final left = (before?.moving ?? 0) + (moving ? 1 : -1);
    _bigFiles[peerId] = (
      moving: left,
      wait: left > 0 ? null : Timer(bigFileWait, () => _bigFileGone(peerId)),
    );
    if (before == null && _bigFiles.length == 1) onBigFile?.call(true);
    if (left == 0 && done) unawaited(_bigFileDone(peerId));
  }

  Future<void> _bigFileDone(String peerId) async {
    // The time first: the page reads it when the file is no longer under way.
    if (running) await _markSynced(peerId);
    if (_bigFiles[peerId]?.moving == 0) _bigFileGone(peerId);
  }

  void _bigFileGone(String peerId) {
    final gone = _bigFiles.remove(peerId);
    gone?.wait?.cancel();
    if (gone != null && _bigFiles.isEmpty) onBigFile?.call(false);
  }

  /// The sync config of the device a conflict came from, for resolving it,
  /// or null when P2P is off or the device is not reachable. A null
  /// [peerId] means an untagged record: the only paired device, if there is
  /// exactly one.
  Future<NextcloudConfig?> configForConflict(String? peerId) async {
    if (!running) return null;
    final paired = peers();
    final id = peerId ?? (paired.length == 1 ? paired.single.nodeId : null);
    if (id == null || !paired.any((peer) => peer.nodeId == id)) return null;
    try {
      final config = await peerConfig(id);
      return await _reachable(config, probeTimeout) ? config : null;
    } on Object {
      return null;
    }
  }

  Future<NextcloudConfig> peerConfig(String peerId) async {
    final port = await node.openPort(peerId);
    if (_secrets[peerId] == '') await _missingSecrets();
    return NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: _nodeId!,
      password: _secrets[peerId] ?? '',
      kind: 'peer',
      peerId: peerId,
    );
  }

  /// Any HTTP answer from the peer's DAV root within [patience], even a
  /// 401 or 405, means the tunnel reaches it.
  Future<bool> _reachable(NextcloudConfig config, Duration patience) async {
    final client = HttpClient()..connectionTimeout = patience;
    try {
      final request = await client
          .openUrl('OPTIONS', Uri.parse(config.serverUrl))
          .timeout(patience);
      final response = await request.close().timeout(patience);
      await response.drain<void>().timeout(patience);
      return true;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// How long a peer may take to answer before this pass skips it.
  @visibleForTesting
  static Duration probeTimeout = const Duration(seconds: 6);

  /// A little more than the tunnel gives one connection (`CONNECT_TIMEOUT` in
  /// `p2p_node.rs`).
  static const dialTimeout = Duration(seconds: 32);

  Future<bool> _notify(String peerId) async =>
      _post(await peerConfig(peerId), '/tylog-notify');

  Future<bool> _post(
    NextcloudConfig config,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(
        Uri.parse(config.serverUrl).replace(path: path),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        basicAuth(config.username, config.password),
      );
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      await response.drain<void>();
      return response.statusCode == HttpStatus.noContent;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Whether this device runs the sync with [peerId] (and so records the
  /// pair's conflicts); the other side only serves its vault.
  bool _leads(String peerId) => (_nodeId ?? '').compareTo(peerId) < 0;

  String _secretKey(String peerId) => 'p2p-dav-$vaultId-$peerId';

  String _shareSecretKey(String peerId) => 'p2p-share-$vaultId-$peerId';

  static String _secretFor(String code) =>
      sha256.convert(utf8.encode('tylog-dav:$code')).toString();

  bool _disposed = false;

  /// Stopping goes on after [dispose]; by then nobody listens any more.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop().then((_) => live.close()));
    super.dispose();
  }
}

/// A run that a device which leads has begun with this one.
class _ServedRun {
  _ServedRun(this.pending);

  final mark = P2pService.newSecret().substring(0, 16);
  final at = DateTime.now().toUtc();

  /// What waited for the device when it began, with the count of writes.
  final Map<String, int> pending;

  /// What it has fetched since, and whether any file moved.
  final fetched = <String, DateTime>{};
  bool moved = false;
}

/// A vault one paired device offers another: its name and the new pair's
/// secret. The secret travels inside the existing pairing's encrypted tunnel.
class VaultOffer {
  const VaultOffer({required this.vaultName, required this.secret});

  final String vaultName;
  final String secret;

  Map<String, Object?> toJson() => {'vault': vaultName, 'secret': secret};

  static VaultOffer? fromJson(Map<String, Object?> json) {
    final name = json['vault'];
    final secret = json['secret'];
    if (name is! String || name.trim().isEmpty) return null;
    if (secret is! String || secret.length < 32) return null;
    return VaultOffer(vaultName: name.trim(), secret: secret);
  }
}
