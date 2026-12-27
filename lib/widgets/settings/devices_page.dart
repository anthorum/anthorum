import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:typst_flutter/typst_flutter.dart' show PeerError;

import '../../p2p/p2p_service.dart';
import '../../p2p/pairing_code.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'pair_confirm_sheet.dart';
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
  /// A code typed, pasted or scanned; kept so a pairing that was cancelled or
  /// failed is still in the field.
  final _code = TextEditingController();
  String? _shownCode;
  Timer? _codeExpiry;
  bool _expired = false;
  bool _makingCode = false;
  bool _askedForCode = false;
  bool _busy = false;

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
    _codeExpiry?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    _showFirstCode();
    setState(() {});
  }

  /// The code is on the page as soon as pairing is possible.
  void _showFirstCode() {
    if (_askedForCode || !service.running) return;
    _askedForCode = true;
    unawaited(_showCode());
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
    await _report('make a pairing code', () async {
      final code = PairingCode(
        await service.pairingCode(),
        vaultName: widget.vaultName,
        noteCount: widget.noteCount,
      ).encode();
      if (!mounted) return;
      _codeExpiry?.cancel();
      _codeExpiry = Timer(codeLifetime, () {
        if (!mounted) return;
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
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) showSnack(context, 'Code copied');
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
    final pair = await showDialog<bool>(
      context: context,
      builder: (_) => _TypeCodeDialog(
        code: _code,
        onCopyMine: _shownCode == null ? null : _copyCode,
      ),
    );
    if (pair == true && mounted) await _pair();
  }

  Future<void> _pair() async {
    final code = PairingCode.parse(_code.text);
    if (code.node.isEmpty) {
      showSnack(context, 'This is not a pairing code');
      return;
    }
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

  Future<void> _pairNow() async {
    setState(() => _busy = true);
    await _report('pair the device', () async {
      final peer = await service.pair(_code.text.trim());
      _code.clear();
      if (mounted) showSnack(context, 'Paired with ${peer.name}');
      unawaited(service.syncAll());
    });
    if (mounted) setState(() => _busy = false);
  }

  /// The QR code, or what stands in its place.
  Widget _codeArea(ThemeData theme) {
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
              semanticsLabel: 'Pairing code for ${widget.vaultName}',
            ),
          ),
          const SizedBox(height: kSpace8),
          Text(
            'Works once, for ${codeLifetime.inMinutes} minutes',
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
    return SettingsPage(
      title: 'Add device to ${widget.vaultName}',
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
                      'Open Anthorum on the other device, choose Add device '
                      'and scan this.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: kSpace16),
                    Center(child: _codeArea(theme)),
                    const SizedBox(height: kSpace24),
                    if (canScan) ...[
                      FilledButton.icon(
                        onPressed: _busy ? null : _scan,
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('Scan their code instead'),
                      ),
                      const SizedBox(height: kSpace8),
                      TextButton(
                        onPressed: _busy ? null : _type,
                        child: const Text('Type or paste a code'),
                      ),
                    ] else
                      FilledButton(
                        onPressed: _busy ? null : _type,
                        child: const Text('Type or paste a code'),
                      ),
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
              const SizedBox(height: kSpace8),
              TextButton.icon(
                onPressed: onCopyMine,
                icon: const Icon(Icons.copy_outlined),
                label: const Text('Copy my code'),
              ),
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
            child: const Text('Pair'),
          ),
        ],
      );
    },
  );
}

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
    appBar: AppBar(title: const Text('Scan pairing code')),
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
