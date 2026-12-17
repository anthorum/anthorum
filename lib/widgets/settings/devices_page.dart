import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:typst_flutter/typst_flutter.dart' show PeerError;

import '../../p2p/p2p_service.dart';
import '../../p2p/pairing_code.dart';
import '../../p2p/peer_entry.dart';
import '../app_icons.dart';
import '../constants.dart';
import '../ds/app_sheet.dart';
import '../ds/app_tile.dart';
import '../snack.dart';
import 'pair_confirm_sheet.dart';
import 'scope_note.dart';
import 'settings_page.dart';

/// Pair devices for P2P sync and see each one's state.
class DevicesPage extends StatefulWidget {
  const DevicesPage({
    super.key,
    required this.service,
    required this.vaultName,
    this.noteCount,
    this.peerErrors = const {},
  });

  final P2pService service;

  /// The open vault, which pairing adds the device to.
  final String vaultName;

  /// Notes in the open vault, shown with a pairing code and used to warn
  /// before pairing it with a different vault; null when not indexed yet.
  final int? noteCount;

  /// Last sync failure per peer node id (from the workspace).
  final Map<String, String> peerErrors;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  final _code = TextEditingController();
  String? _shownCode;
  Timer? _codeExpiry;
  bool _busy = false;

  /// How long a shown code stays valid (the node accepts it once, for 10
  /// minutes); after that the page stops showing it.
  static const codeLifetime = Duration(minutes: 10);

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
  }

  @override
  void dispose() {
    service.removeListener(_changed);
    _codeExpiry?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on PeerError catch (error) {
      if (mounted) showSnack(context, error.message);
    } catch (error) {
      if (mounted) showSnack(context, '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showCode() => _run(() async {
    final code = PairingCode(
      await service.pairingCode(),
      vaultName: widget.vaultName,
      noteCount: widget.noteCount,
    ).encode();
    _codeExpiry?.cancel();
    _codeExpiry = Timer(codeLifetime, () {
      if (!mounted) return;
      setState(() => _shownCode = null);
      showSnack(context, 'The pairing code expired. Show a new one.');
    });
    setState(() => _shownCode = code);
  });

  Future<void> _scan() async {
    final code = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _PairingScanner()));
    if (code == null || !mounted) return;
    _code.text = code;
    await _pair();
  }

  Future<void> _pair() async {
    final code = PairingCode.parse(_code.text);
    final theirs = code.vaultName;
    if (theirs != null) {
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

  Future<void> _pairNow() => _run(() async {
    final peer = await service.pair(_code.text.trim());
    _code.clear();
    if (mounted) showSnack(context, 'Paired with ${peer.name}');
    unawaited(service.syncAll());
  });

  String _subtitle(PeerEntry peer) {
    final error = widget.peerErrors[peer.nodeId];
    if (error != null) return 'Last try failed: $error';
    final last = peer.lastSyncAt;
    final route = peer.lastRoute == 'relay' ? ' · via relay' : '';
    final state = last == null
        ? 'Not synced yet'
        : 'Synced ${_ago(last)}$route';
    // The leading device keeps the pair's conflict list; say where it is.
    if (!service.running || service.leads(peer.nodeId)) return state;
    return '$state\nConflicts with this device are listed on ${peer.name}';
  }

  static String _ago(DateTime at) {
    final elapsed = DateTime.now().toUtc().difference(at.toUtc());
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
    if (elapsed.inDays < 1) return '${elapsed.inHours} h ago';
    return '${elapsed.inDays} d ago';
  }

  Future<void> _peerMenu(PeerEntry peer) async {
    final action = await showAppSheet<String>(
      context,
      builder: (context) => AppSheet(
        title: peer.name,
        children: [
          ListTile(
            leading: const Icon(AppIcons.sync),
            title: const Text('Sync now'),
            onTap: () => Navigator.pop(context, 'sync'),
          ),
          ListTile(
            leading: const Icon(AppIcons.delete),
            title: const Text('Remove device'),
            subtitle: const Text('It stops syncing with this vault'),
            onTap: () => Navigator.pop(context, 'remove'),
          ),
        ],
      ),
    );
    if (action == 'sync') {
      await _run(() async {
        final ok = await service.syncWith(peer.nodeId);
        if (mounted) {
          showSnack(context, ok ? 'Synced with ${peer.name}' : 'Sync failed');
        }
      });
    } else if (action == 'remove') {
      await _run(() => service.removePeer(peer.nodeId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final peers = service.peers();
    final unavailable = service.unavailable;
    return SettingsPage(
      title: 'Devices',
      children: [
        Padding(
          padding: const EdgeInsets.all(kSpace8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sync this vault directly with your other devices, without '
                'a server. Both devices must have Anthorum open.',
                style: theme.textTheme.bodyMedium,
              ),
              ScopeNote('Vault: ${widget.vaultName}'),
              if (unavailable != null) ...[
                const SizedBox(height: kSpace8),
                Text(
                  unavailable,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        for (final peer in peers)
          AppTile(
            icon: AppIcons.syncManaged,
            title: peer.name,
            subtitle: _subtitle(peer),
            onTap: _busy ? null : () => _peerMenu(peer),
          ),
        if (service.running) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(kSpace8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pair a device with ${widget.vaultName}',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: kSpace8),
                Text(
                  canScan
                      ? 'On one device show a code; on this one scan it or '
                            'paste it. The code works once, for 10 minutes.'
                      : 'On one device show a code; on the other scan it or '
                            'paste it. The code works once, for 10 minutes.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: kSpace8),
                if (_shownCode != null) ...[
                  Center(
                    child: Container(
                      key: const ValueKey('pairing-qr'),
                      color: Colors.white,
                      padding: const EdgeInsets.all(kSpace8),
                      child: QrImageView(
                        data: _shownCode!,
                        size: 240,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: kSpace8),
                  Text(
                    'Adds a device to ${widget.vaultName}',
                    style: theme.textTheme.bodyMedium,
                  ),
                  SelectableText(
                    _shownCode!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _shownCode!));
                      if (context.mounted) showSnack(context, 'Code copied');
                    },
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Copy code'),
                  ),
                ] else
                  OutlinedButton(
                    onPressed: _busy ? null : _showCode,
                    child: const Text('Show a code'),
                  ),
                const SizedBox(height: kSpace16),
                if (canScan) ...[
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan a code'),
                  ),
                  const SizedBox(height: kSpace8),
                ],
                TextField(
                  controller: _code,
                  decoration: const InputDecoration(
                    labelText: 'Code from the other device',
                  ),
                  maxLines: 2,
                  minLines: 1,
                ),
                const SizedBox(height: kSpace8),
                FilledButton(
                  onPressed: _busy ? null : _pair,
                  child: const Text('Pair'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Full-screen camera that returns the first pairing code it reads.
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
      if (value != null && value.startsWith('TYLOG')) {
        _done = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan pairing code')),
    body: MobileScanner(
      onDetect: _detected,
      errorBuilder: (context, error) => Center(
        child: Padding(
          padding: const EdgeInsets.all(kSpace16),
          child: Text(
            'The camera is not available (${error.errorCode.name}). '
            'Paste the code instead.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}
