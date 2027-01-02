import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, GroupSpace, readGroupMe, readGroupSpace;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:typst_flutter/typst_flutter.dart' show PeerError;

import '../../p2p/p2p_service.dart';
import '../../p2p/pairing_code.dart';
import '../../p2p/peer_entry.dart';
import '../../group_spaces.dart' show GroupFile;
import '../send_group_file.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart';
import 'pair_confirm_sheet.dart';
import 'settings_page.dart';

// Surface: settingsSync
// Frame: sync_devices_page
/// Share with someone: the code another device scans, the Invitation file for
/// a shared vault, and a line for each connected device.
///
/// Pops a [PairingCode] that is for another shared vault than the open one, to
/// be used there.
class DevicesPage extends StatefulWidget {
  const DevicesPage({
    super.key,
    required this.service,
    required this.vaultName,
    this.noteCount,
    this.peerErrors = const {},
    this.handOut,
    this.code,
  });

  final P2pService service;

  /// The open vault, which pairing adds the device to.
  final String vaultName;

  /// Notes in the open vault, shown with a pairing code and used to warn
  /// before pairing it with a different vault; null when not indexed yet.
  final int? noteCount;

  /// Last sync failure per peer node id (from the workspace).
  final Map<String, String> peerErrors;

  /// How the Invitation leaves the device; null is the real share.
  final HandOut? handOut;

  /// A code scanned in another vault, for this shared one: used at once.
  final PairingCode? code;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  /// A code typed, pasted or scanned; kept, all selected, when the question
  /// before connecting was cancelled. Empty after a try.
  final _code = TextEditingController();
  String? _shownCode;

  /// The part of the shown code that the other device is let in with.
  String? _liveCode;
  Timer? _codeExpiry;
  bool _expired = false;
  bool _makingCode = false;
  bool _askedForCode = false;
  bool _busy = false;

  /// The devices and when each joined, as they were when the code appeared.
  Map<String, DateTime> _atCode = const {};

  /// The devices seen so far, to sync with a new one at once.
  late final Set<String> _seen = {for (final p in service.peers()) p.nodeId};

  /// The vault name the other device showed, by its node id.
  final _theirs = <String, String>{};

  /// Set when this is a shared vault that an Invitation can be made of.
  ({GroupSpace space, String me})? _group;

  /// The devices there were when this one began to connect.
  Set<String> _beforePair = const {};

  /// Keeps "just now" true.
  late final Timer _clock;

  /// How long a shown code stays valid (the node accepts it once, for 10
  /// minutes); after that the page stops showing it.
  static const codeLifetime = Duration(minutes: 10);

  /// From [kSidePeekMinWidth] the column stops growing here.
  static const _wideColumn = 480.0;

  static const _qrSize = 240.0;

  /// Phones and Macs have a camera API the scanner supports.
  static bool get canScan =>
      !kIsWeb &&
      const {
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }.contains(defaultTargetPlatform);

  P2pService get service => widget.service;

  @override
  void initState() {
    super.initState();
    service.addListener(_changed);
    _seen;
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    unawaited(_readGroup());
  }

  Future<void> _readGroup() async {
    final storage = service.vault.storage;
    try {
      final space = await readGroupSpace(storage);
      final me = space == null ? null : await readGroupMe(storage);
      if (mounted && space != null && me != null) {
        setState(() => _group = (space: space, me: me));
      }
    } on Object catch (error, stack) {
      // The code still works; only the Invitation is not offered.
      unawaited(AppLog.instance?.record('read the shared vault', error, stack));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not in initState: a failure is said on the page around this one.
    _showFirstCode();
  }

  @override
  void dispose() {
    service.removeListener(_changed);
    // A code is good only while its page is open.
    _retire();
    _clock.cancel();
    _codeExpiry?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _retire() {
    final code = _liveCode;
    _liveCode = null;
    if (code != null) service.retireCode(code);
  }

  /// Whether a device joined since the shown code appeared, which used it.
  bool get _codeUsed =>
      service.peers().any((p) => _atCode[p.nodeId] != p.pairedAt);

  void _changed() {
    if (!mounted) return;
    // While this device connects, the other one has not said yes yet.
    for (final peer in _busy ? const <PeerEntry>[] : service.peers()) {
      // Nothing else starts the first sync before the next round.
      if (_seen.add(peer.nodeId)) unawaited(service.syncAll());
    }
    _showFirstCode();
    setState(() {});
  }

  /// The code is on the page as soon as pairing is possible.
  void _showFirstCode() {
    if (_askedForCode || !service.running) return;
    _askedForCode = true;
    unawaited(_showCode());
    if (widget.code case final code?) {
      _code.text = code.encode();
      // It was scanned for this very box: nothing is left to ask.
      unawaited(_pair(asked: true));
    }
  }

  Future<void> _report(String doing, Future<void> Function() action) async {
    await guarded(context, doing, () async {
      try {
        await action();
      } on PeerError catch (error) {
        // Its text is written for the person.
        if (mounted) showSnack(context, error.message);
      }
      return true;
    });
  }

  Future<void> _showCode() async {
    _makingCode = true;
    _expired = false;
    if (mounted) setState(() {});
    _retire();
    await _report('make a code', () async {
      // A code that hides which shared vault it is for could join another one.
      final space = await readGroupSpace(service.vault.storage);
      final node = await service.pairingCode();
      if (!mounted) return service.retireCode(node);
      _liveCode = node;
      _atCode = {for (final p in service.peers()) p.nodeId: p.pairedAt};
      final code = PairingCode(
        node,
        vaultName: widget.vaultName,
        noteCount: widget.noteCount,
        space: space?.id,
        people: [
          for (final m in space?.people ?? const <GroupMember>[])
            (id: m.id, name: m.name),
        ],
      ).encode();
      _codeExpiry?.cancel();
      _codeExpiry = Timer(codeLifetime, () {
        // A code that was used does not expire: its device stays listed.
        if (!mounted || _codeUsed) return;
        _retire();
        setState(() {
          _shownCode = null;
          _expired = true;
        });
      });
      _shownCode = code;
    });
    if (mounted) setState(() => _makingCode = false);
  }

  Future<void> _copyCode() async {
    final code = _shownCode;
    if (code == null) {
      showSnack(context, 'This code expired');
      return;
    }
    await copyText(context, code, said: 'Code copied');
  }

  Future<void> _scan() async {
    final code = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _PairingScanner()));
    if (code == null || !mounted) return;
    // The camera did not start and the user chose to type instead.
    if (code.isEmpty) return _type();
    _code.text = code;
    await _pair();
  }

  Future<void> _type() async {
    // What is typed or pasted next replaces what is there.
    _code.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _code.text.length,
    );
    final pair = await showDialog<bool>(
      context: context,
      builder: (_) => _TypeCodeDialog(
        code: _code,
        onCopyMine: _shownCode == null ? null : _copyCode,
      ),
    );
    if (pair == true && mounted) await _pair();
  }

  Future<void> _pair({bool asked = false}) async {
    final code = PairingCode.parse(_code.text);
    if (code.node.isEmpty) {
      showSnack(context, 'This is not a code from Anthorum');
      return;
    }
    final GroupSpace? mine;
    try {
      mine = await readGroupSpace(service.vault.storage);
    } on Object catch (error) {
      if (mounted) {
        showSnack(context, errorText(error, doing: 'read the box'));
      }
      return;
    }
    if (!mounted) return;
    final theirs = code.vaultName;
    // A shared vault is joined with itself only, never with another vault.
    if (code.space != null && code.space != mine?.id) {
      return Navigator.of(context).pop(code);
    }
    if (mine != null && code.space == null && !_sameVault(theirs)) {
      _code.clear();
      showSnack(
        context,
        '${theirs == null ? 'That code' : 'That code is for $theirs. It'} '
        'cannot be used in ${widget.vaultName}, which is shared. Open '
        '${widget.vaultName} on the other device and scan its code.',
        duration: const Duration(seconds: 10),
      );
      return;
    }
    if (theirs != null && code.space == null && !asked) {
      final ok = await showAppSheet<bool>(
        context,
        isScrollControlled: true,
        builder: (_) => PairConfirmSheet(
          theirVault: theirs,
          theirNotes: code.noteCount,
          myVault: widget.vaultName,
          myNotes: widget.noteCount,
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _pairNow();
  }

  Future<void> _pairNow() async {
    _beforePair = {for (final p in service.peers()) p.nodeId};
    setState(() => _busy = true);
    await _report('connect the device', () async {
      final theirs = PairingCode.parse(_code.text).vaultName;
      final peer = await service.pair(_code.text.trim());
      if (theirs != null) _theirs[peer.nodeId] = theirs;
      // Here the code was used, not shown: this page's own stays.
      _atCode = {..._atCode, peer.nodeId: peer.pairedAt};
      unawaited(service.syncAll());
    });
    if (!mounted) return;
    // Also after a failure: the next code must not land behind this one.
    _code.clear();
    setState(() => _busy = false);
  }

  bool _sameVault(String? theirs) =>
      theirs?.trim().toLowerCase() == widget.vaultName.trim().toLowerCase();

  /// What a connected device shares with this one and how fresh it is.
  String _line(PeerEntry peer) {
    final theirs = _theirs[peer.nodeId];
    final mine = widget.vaultName;
    final what = theirs == null || _group != null || _sameVault(theirs)
        ? 'Shares only "$mine"'
        : 'Shares "$mine" as one with "$theirs"';
    if (service.paused(peer.nodeId)) return '$what · syncing is paused';
    if (peer.lastSyncAt == null) {
      return '$what · not synced yet. Keep Anthorum open on both devices.';
    }
    final at = peer.sameSince;
    return '$what · '
        '${at == null ? 'not up to date yet' : 'up to date ${syncAgo(at)}'}';
  }

  Widget _device(ThemeData theme, PeerEntry peer) {
    final error = widget.peerErrors[peer.nodeId];
    // Paired is not yet connected: only a sync shows that the two reach each
    // other.
    final connected = peer.lastSyncAt != null && !service.paused(peer.nodeId);
    return Semantics(
      liveRegion: true,
      child: AppTile(
        icon: error != null
            ? Icons.error_outline
            : connected
            ? Icons.check_circle_outline
            : AppIcons.syncManaged,
        title: error == null && connected
            ? 'Connected: ${peer.name}'
            : peer.name,
        subtitle: error == null ? _line(peer) : null,
        meta: error == null
            ? null
            : Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
      ),
    );
  }

  /// The QR code, or what stands in its place.
  Widget _codeArea(ThemeData theme) {
    if (_shownCode != null && _codeUsed) {
      return FilledButton.tonal(
        onPressed: _showCode,
        child: const Text('New code for another device'),
      );
    }
    final shown = _shownCode;
    if (shown != null) {
      return Column(
        children: [
          // Black on white in both themes, so every camera reads it.
          Container(
            key: const ValueKey('pairing-qr'),
            color: Colors.white,
            padding: const EdgeInsets.all(kSpace8),
            child: QrImageView(
              data: shown,
              size: _qrSize,
              backgroundColor: Colors.white,
              semanticsLabel: 'Code to share ${widget.vaultName}',
            ),
          ),
          const SizedBox(height: kSpace8),
          Text(
            'Works once, for ${codeLifetime.inMinutes} minutes, '
            'while this page is open',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
      );
    }
    if (_makingCode) {
      return const SizedBox.square(
        dimension: _qrSize,
        child: Center(child: LoadingIndicator()),
      );
    }
    return Column(
      children: [
        if (_expired) ...[
          Semantics(
            liveRegion: true,
            child: Text('This code expired', style: theme.textTheme.bodyMedium),
          ),
          const SizedBox(height: kSpace8),
        ],
        FilledButton.tonal(onPressed: _showCode, child: const Text('New code')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unavailable = service.unavailable;
    final wide = MediaQuery.sizeOf(context).width >= kSidePeekMinWidth;
    final group = _group;
    final peers = [
      for (final peer in service.peers())
        if (!_busy || _beforePair.contains(peer.nodeId)) peer,
    ];
    return SettingsPage(
      title: 'Share ${widget.vaultName}',
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: wide ? _wideColumn : double.infinity,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace16,
                vertical: kSpace8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (unavailable != null)
                    Text(
                      unavailable,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  if (service.running) ...[
                    Text(
                      '${group == null ? 'On' : 'Are they with you? On'} the '
                      'other device, open Anthorum, tap More, Boxes, Scan a '
                      'code.'
                      '${group == null ? '' : ' If they are somewhere else, '
                                'tap Send invitation.'}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: kSpace16),
                    Center(child: _codeArea(theme)),
                    const SizedBox(height: kSpace16),
                    if (_busy)
                      Semantics(
                        liveRegion: true,
                        child: const Text(
                          'Connecting…',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    for (final peer in peers) _device(theme, peer),
                    const SizedBox(height: kSpace8),
                    if (group != null) ...[
                      FilledButton.icon(
                        onPressed: () => unawaited(
                          sendGroupFileSaying(
                            context,
                            service.vault.storage,
                            group.space,
                            GroupFile.invite,
                            memberId: group.me,
                            handOut: widget.handOut,
                          ),
                        ),
                        icon: const Icon(Icons.send_outlined),
                        label: const Text('Send invitation'),
                      ),
                      const SizedBox(height: kSpace8),
                    ],
                    if (canScan) ...[
                      // One main button: the invitation, where there is one.
                      group == null
                          ? FilledButton.icon(
                              onPressed: _busy ? null : _scan,
                              icon: const Icon(Icons.qr_code_scanner),
                              label: const Text('Scan their code instead'),
                            )
                          : TextButton.icon(
                              onPressed: _busy ? null : _scan,
                              icon: const Icon(Icons.qr_code_scanner),
                              label: const Text('Scan their code instead'),
                            ),
                      const SizedBox(height: kSpace8),
                      TextButton(
                        onPressed: _busy ? null : _type,
                        child: const Text('Type or paste a code'),
                      ),
                    ] else if (group != null)
                      TextButton(
                        onPressed: _busy ? null : _type,
                        child: const Text('Type or paste a code'),
                      )
                    else
                      FilledButton(
                        onPressed: _busy ? null : _type,
                        child: const Text('Type or paste a code'),
                      ),
                    if (peers.isNotEmpty) ...[
                      const SizedBox(height: kSpace8),
                      TextButton(
                        onPressed: () => Navigator.maybePop(context),
                        child: const Text('Done'),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A code from another device: scanned, or typed where there is no camera.
/// Null when the person gave up.
Future<PairingCode?> askPairingCode(BuildContext context) async {
  if (_DevicesPageState.canScan) {
    final code = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _PairingScanner()));
    if (code == null || !context.mounted) return null;
    if (code.isNotEmpty) return PairingCode.parse(code);
  }
  // Not disposed: the dialog still shows it while it closes.
  final typed = TextEditingController();
  final connect = await showDialog<bool>(
    context: context,
    builder: (_) => _TypeCodeDialog(code: typed),
  );
  return connect == true ? PairingCode.parse(typed.text) : null;
}

// Frame: sync_type_code_dialog
/// A code typed or pasted by hand, and this device's own code as text for a
/// device that cannot scan. Pops true to pair with what [code] holds.
class _TypeCodeDialog extends StatelessWidget {
  const _TypeCodeDialog({required this.code, this.onCopyMine});

  final TextEditingController code;

  /// Null while this page shows no code.
  final VoidCallback? onCopyMine;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: code,
    builder: (context, value, _) {
      final filled = value.text.trim().isNotEmpty;
      return AlertDialog(
        scrollable: true,
        title: const Text('Type or paste a code'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: code,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Code from the other device',
                  border: kFieldBorder,
                ),
                maxLines: 2,
                minLines: 1,
              ),
              if (onCopyMine != null) ...[
                const SizedBox(height: kSpace8),
                TextButton.icon(
                  onPressed: onCopyMine,
                  icon: const Icon(Icons.copy_outlined),
                  label: const Text('Copy my code'),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: filled ? () => Navigator.pop(context, true) : null,
            child: const Text('Connect'),
          ),
        ],
      );
    },
  );
}

// Surface: settingsSync
/// Full-screen camera that returns the first pairing code it reads, or an
/// empty text for "Type the code".
class _PairingScanner extends StatefulWidget {
  const _PairingScanner();

  @override
  State<_PairingScanner> createState() => _PairingScannerState();
}

class _PairingScannerState extends State<_PairingScanner> {
  var _done = false;

  void _detected(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue?.trim();
      // What the node's codes begin with since before the app was renamed.
      if (value != null && value.startsWith('TYLOG')) {
        _done = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Scan their code'),
      actions: [
        IconButton(
          icon: const Icon(Icons.keyboard_outlined),
          tooltip: 'Type a code',
          onPressed: () => Navigator.of(context).pop(''),
        ),
      ],
    ),
    body: MobileScanner(
      onDetect: _detected,
      errorBuilder: (context, error) => Center(
        child: Padding(
          padding: const EdgeInsets.all(kSpace16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? 'Anthorum may not use the camera. Allow it in the '
                          "device's settings, or type the code."
                    : 'The camera does not start. Type the code instead.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: kSpace16),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(''),
                child: const Text('Type the code'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
