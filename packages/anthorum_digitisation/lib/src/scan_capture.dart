import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_scan/anthorum_scan.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'scan_camera.dart';

/// Paints a page outline given in frame-relative coordinates (0..1).
class _OutlinePainter extends CustomPainter {
  _OutlinePainter(this.quad, this.color, {this.handles = false});
  final Quad? quad;
  final Color color;
  final bool handles;

  @override
  void paint(Canvas canvas, Size size) {
    final q = quad;
    if (q == null) return;
    final points = [
      for (final p in q.points) Offset(p.x * size.width, p.y * size.height),
    ];
    final path = Path()..addPolygon(points, true);
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.18)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    if (handles) {
      for (final p in points) {
        canvas.drawCircle(p, kSpace12, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_OutlinePainter old) =>
      old.quad != quad || old.color != color || old.handles != handles;
}

// Surface: moreDigitisation
// Frame: scan_capture
/// The camera with the page outline found live; takes the page when the
/// outline holds still, or on the shutter (DS.5).
class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    required this.camera,
    required this.onSave,
    this.initialSaved = 0,
  });

  final ScanCamera camera;

  /// Pages already saved in this session (the title counts on from it).
  final int initialSaved;

  /// Stores a page; [PendingScan.result] may still be flattening, so the
  /// camera is ready for the next page at once.
  final Future<void> Function(PendingScan scan) onSave;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

/// How the Scan screen takes pages: by hand, when the page holds still,
/// or hands-free (phone on a stand): taken when still, then saved after a
/// short countdown unless you touch the check screen, while you change
/// the sheet.
enum CaptureMode { manual, auto, handsFree3, handsFree5 }

extension on CaptureMode {
  Duration? get countdown => switch (this) {
    CaptureMode.handsFree3 => const Duration(seconds: 3),
    CaptureMode.handsFree5 => const Duration(seconds: 5),
    _ => null,
  };
  String get label => switch (this) {
    CaptureMode.manual => 'By hand',
    CaptureMode.auto => 'Auto capture',
    CaptureMode.handsFree3 => 'Hands-free, 3 s',
    CaptureMode.handsFree5 => 'Hands-free, 5 s',
  };
}

class _CaptureScreenState extends State<CaptureScreen> {
  /// Kept while the app runs: the next session starts the same way.
  static CaptureMode _lastMode = CaptureMode.auto;

  StreamSubscription<GrayFrame>? _frames;
  var _live = AutoCapture();
  double? _frameAspect;
  bool _detecting = false;
  bool _torch = false;
  List<double> _zooms = const [];
  double _zoom = 1;
  late int _saved = widget.initialSaved;
  bool _busy = false;
  CaptureMode _mode = _lastMode;
  bool get _auto => _mode != CaptureMode.manual;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await widget.camera.start();
      _frames = widget.camera.frames.listen(_onFrame);
      final zooms = await widget.camera.zoomSteps();
      if (mounted) setState(() => _zooms = zooms);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  /// Detection runs off the UI thread; frames that arrive meanwhile are
  /// skipped, so the preview never stutters.
  Future<void> _onFrame(GrayFrame frame) async {
    if (_busy || _detecting) return;
    _detecting = true;
    final previous = _live.previous?.scaleXY(
      frame.width.toDouble(),
      frame.height.toDouble(),
    );
    (Quad, Float32List)? found;
    try {
      found = await _detectInFrame(frame, previous);
    } finally {
      _detecting = false;
    }
    if (!mounted || _busy) return;
    _frameAspect = frame.width / frame.height;
    final take = _live.add(
      found?.$1.scaleXY(1 / frame.width, 1 / frame.height),
      signature: found?.$2,
    );
    setState(() {});
    if (_auto && take) unawaited(_capture());
  }

  Future<void> _capture() async {
    if (_busy) return;
    setState(() => _busy = true);
    final hint = _live.previous ?? _live.shown, hintAspect = _frameAspect;
    _live.taken();
    final countdown = _mode.countdown;
    try {
      final photo = await widget.camera.takePicture();
      if (!mounted) return;
      final pending = await Navigator.push<PendingScan>(
        context,
        MaterialPageRoute(
          builder: (_) => PageCheckScreen(
            photo: photo,
            hint: hint,
            hintAspect: hintAspect,
            autoSave: countdown,
          ),
        ),
      );
      if (pending != null) unawaited(_store(pending));
      // Hands-free: the sheet was changed during the countdown, unseen by
      // the camera, so the next steady page is a new one.
      if (countdown != null && pending != null) _live = AutoCapture();
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'take the page',
          error,
          stack: stack,
        );
      }
    } finally {
      // The camera rests while the page is checked (less heat).
      await widget.camera.resume();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Flattening and storing run while the camera looks for the next page.
  Future<void> _store(PendingScan pending) async {
    try {
      await widget.onSave(pending);
      if (mounted) setState(() => _saved++);
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'save the page',
          error,
          stack: stack,
        );
      }
    }
  }

  Future<void> _toggleTorch() async {
    final on = !_torch;
    final done = await widget.camera.setTorch(on);
    if (!mounted) return;
    if (done) {
      setState(() => _torch = on);
    } else {
      showSnack(context, 'This camera has no flashlight');
    }
  }

  /// Steps 1x, 2x, 3x ... and back to 1x. A page the phone fills less of
  /// keeps the camera out of its own shadow and lets a telephoto lens in.
  Future<void> _nextZoom() async {
    if (_zooms.length < 2) return;
    final i = _zooms.indexOf(_zoom);
    final next = _zooms[(i + 1) % _zooms.length];
    try {
      await widget.camera.setZoom(next);
      if (mounted) setState(() => _zoom = next);
    } catch (error, stack) {
      if (mounted) {
        showError(ScaffoldMessenger.of(context), 'zoom', error, stack: stack);
      }
    }
  }

  String get _zoomLabel =>
      '${_zoom == _zoom.roundToDouble() ? _zoom.round() : _zoom}×';

  @override
  void dispose() {
    unawaited(_frames?.cancel());
    unawaited(widget.camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          [
            'Scan',
            if (_zoom != 1) _zoomLabel,
            if (_saved > 0) '$_saved saved',
          ].join(' · '),
        ),
        actions: [
          if (_zooms.length > 1)
            IconButton(
              tooltip: 'Zoom $_zoomLabel',
              icon: const Icon(Icons.zoom_in_outlined),
              onPressed: _error == null ? _nextZoom : null,
            ),
          IconButton(
            tooltip: _torch ? 'Flashlight on' : 'Flashlight off',
            isSelected: _torch,
            icon: const Icon(Icons.flashlight_off_outlined),
            selectedIcon: const Icon(Icons.flashlight_on_outlined),
            onPressed: _error == null ? _toggleTorch : null,
          ),
          PopupMenuButton<CaptureMode>(
            tooltip: _mode.label,
            initialValue: _mode,
            icon: Icon(switch (_mode) {
              CaptureMode.manual => Icons.motion_photos_off_outlined,
              CaptureMode.auto => Icons.motion_photos_auto_outlined,
              _ => Icons.timer_outlined,
            }),
            onSelected: (mode) => setState(() {
              _mode = _lastMode = mode;
              _live = AutoCapture();
            }),
            itemBuilder: (_) => [
              for (final mode in CaptureMode.values)
                CheckedPopupMenuItem(
                  value: mode,
                  checked: mode == _mode,
                  child: Text(mode.label),
                ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: _error != null
            ? AppEmptyState.error(
                title: 'Camera unavailable',
                hint:
                    'Allow the camera for Anthorum, or import photos instead.',
                details: '$_error',
              )
            : Center(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    widget.camera.preview(),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _OutlinePainter(_live.shown, scheme.primary),
                        ),
                      ),
                    ),
                    if (_busy) const LoadingIndicator(),
                  ],
                ),
              ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: _error == null
          ? FloatingActionButton.large(
              tooltip: 'Take the page',
              onPressed: _busy ? null : _capture,
              child: const Icon(Icons.camera_alt_outlined),
            )
          : null,
    );
  }
}

// Image work on another isolate. These stay top-level: a closure made inside a
// State method can carry the State with it, and Isolate.run then throws
// "object is unsendable".

/// One live frame's page outline and its signature.
Future<(Quad, Float32List)?> _detectInFrame(GrayFrame frame, Quad? previous) =>
    Isolate.run(() {
      final quad = detectPage(
        frame.gray,
        frame.width,
        frame.height,
        cb: frame.cb,
        cr: frame.cr,
        previous: previous,
      );
      if (quad == null) return null;
      return (quad, pageSignature(frame.gray, frame.width, frame.height, quad));
    });

Future<(Quad, bool)> _findPage(
  RgbaImage image,
  Quad? hint,
  double? hintAspect,
) => Isolate.run(() => findPage(image, hint: hint, hintAspect: hintAspect));

Future<Uint8List> _blackAndWhitePreview(RgbaImage image, Quad quad) =>
    Isolate.run(() {
      final page = flattenPage(image, quad, maxSide: 1600);
      return encodeJpeg(filteredPage(page, const ViewFilter()), quality: 85);
    });

Future<ScanResult> _flattenPhoto(Uint8List photo, RgbaImage image, Quad quad) =>
    Isolate.run(() => scanFromDecoded(photo, image, quad));

/// The flat page of a kept photo, its corners already chosen.
Future<ScanResult> flattenKept(Uint8List photo, Quad quad) async =>
    _flattenPhoto(photo, await decodeOnPlatform(photo), quad);

/// A page the reviewer accepted: the flat page is made (in an isolate) while
/// the camera goes on, once somebody asks for [result].
class PendingScan {
  PendingScan(this._flatten, {required this.photo, required this.quad});
  final Future<ScanResult> Function() _flatten;
  late final Future<ScanResult> result = _flatten();

  /// The photo as taken, saved as the page when flattening fails.
  final Uint8List photo;

  /// The page's corners in [photo].
  final Quad quad;
}

// Surface: moreDigitisation
// Frame: scan_page_check
/// Corners of the found page over the photo: drag to fix, then save the flat
/// page. The contrast button previews the black-and-white view (DS.6).
class PageCheckScreen extends StatefulWidget {
  const PageCheckScreen({
    super.key,
    required this.photo,
    this.hint,
    this.hintAspect,
    this.autoSave,
    this.onUnreadable,
  });

  final Uint8List photo;

  /// The photo is no picture that can be read.
  final VoidCallback? onUnreadable;

  /// Hands-free: save the found page after this long unless the screen is
  /// touched first. Null waits for Save.
  final Duration? autoSave;

  /// The live view's outline just before the photo (frame-relative) and the
  /// live frame's width / height: the photo check starts from it.
  final Quad? hint;
  final double? hintAspect;

  @override
  State<PageCheckScreen> createState() => _PageCheckScreenState();
}

/// The photo decoded by the platform (fast, native; upright as the device
/// shows it), as RGBA. Falls back to the Dart decoder.
Future<RgbaImage> decodeOnPlatform(Uint8List encoded) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(encoded);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final codec = await descriptor.instantiateCodec();
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width, height = image.height;
    image.dispose();
    if (data == null) throw StateError('no pixels');
    return RgbaImage(data.buffer.asUint8List(), width, height);
  } catch (_) {
    return Isolate.run(() => decodePhoto(encoded));
  }
}

/// A page corner for those who don't drag it: the arrow keys and the actions
/// of a screen reader move it one step, a hundredth of the photo.
class _Corner extends StatefulWidget {
  const _Corner({required this.name, required this.onMove});

  final String name;
  final void Function(double dx, double dy) onMove;

  @override
  State<_Corner> createState() => _CornerState();
}

class _CornerState extends State<_Corner> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      for (final (key, dx, dy) in const [
        (LogicalKeyboardKey.arrowLeft, -1.0, 0.0),
        (LogicalKeyboardKey.arrowRight, 1.0, 0.0),
        (LogicalKeyboardKey.arrowUp, 0.0, -1.0),
        (LogicalKeyboardKey.arrowDown, 0.0, 1.0),
      ])
        SingleActivator(key): () => widget.onMove(dx, dy),
    },
    child: Focus(
      onFocusChange: (on) => setState(() => _focused = on),
      child: Semantics(
        label: '${widget.name} corner of the page',
        customSemanticsActions: {
          for (final (label, dx, dy) in const [
            ('Move left', -1.0, 0.0),
            ('Move right', 1.0, 0.0),
            ('Move up', 0.0, -1.0),
            ('Move down', 0.0, 1.0),
          ])
            CustomSemanticsAction(label: label): () => widget.onMove(dx, dy),
        },
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: _focused
                  ? Border.all(
                      width: 3,
                      color: Theme.of(context).colorScheme.tertiary,
                    )
                  : null,
            ),
            child: const SizedBox.square(dimension: kMinTapTarget),
          ),
        ),
      ),
    ),
  );
}

class _PageCheckScreenState extends State<PageCheckScreen> {
  Quad? _quad; // in photo pixels
  RgbaImage? _image; // decoded once, reused for preview and save
  int _width = 1, _height = 1;
  bool _found = true;
  bool _filter = false;
  bool _saving = false;
  Uint8List? _preview;
  int? _dragging;
  Object? _error;
  Timer? _countdown;
  int _secondsLeft = 0;

  /// Touched, perhaps while the page was still being looked for.
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    unawaited(_detect());
  }

  @override
  void dispose() {
    _countdown?.cancel();
    super.dispose();
  }

  void _startCountdown() {
    final wait = widget.autoSave;
    if (wait == null || !_found || _touched) return;
    _secondsLeft = wait.inSeconds;
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      // Left with Back, the page is still here until it has moved away.
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return timer.cancel();
      }
      if (_secondsLeft <= 1) {
        timer.cancel();
        _save();
      } else {
        setState(() => _secondsLeft--);
      }
    });
  }

  /// Any touch means the page needs a look: wait for Save.
  void _stopCountdown() {
    _touched = true;
    if (_countdown == null) return;
    _countdown!.cancel();
    _countdown = null;
    setState(() => _secondsLeft = 0);
  }

  Future<void> _detect() async {
    try {
      final image = await decodeOnPlatform(widget.photo);
      final (quad, found) = await _findPage(
        image,
        widget.hint,
        widget.hintAspect,
      );
      final width = image.width, height = image.height;
      if (!mounted) return;
      setState(() {
        _image = image;
        _quad = quad;
        _found = found;
        _width = width;
        _height = height;
      });
      _startCountdown();
    } catch (error) {
      if (!mounted) return;
      widget.onUnreadable?.call();
      setState(() => _error = error);
    }
  }

  Future<void> _togglePreview() async {
    if (_filter) {
      setState(() => _filter = false);
      return;
    }
    final quad = _quad, image = _image;
    if (quad == null || image == null) return;
    setState(() {
      _filter = true;
      _preview = null;
    });
    try {
      final bytes = await _blackAndWhitePreview(image, quad);
      if (mounted && _filter) setState(() => _preview = bytes);
    } catch (error, stack) {
      if (!mounted) return;
      setState(() => _filter = false);
      showError(
        ScaffoldMessenger.of(context),
        'make the black-and-white view',
        error,
        stack: stack,
      );
    }
  }

  /// Hands the page back at once; flattening and encoding (seconds on a
  /// phone at 2160p) run in the background.
  void _save() {
    final quad = _quad, image = _image;
    if (quad == null || image == null || _saving) return;
    setState(() => _saving = true);
    final photo = widget.photo;
    Navigator.pop(
      context,
      PendingScan(
        () => _flattenPhoto(photo, image, quad),
        photo: photo,
        quad: quad,
      ),
    );
  }

  void _moveCorner(int i, double dx, double dy) {
    final quad = _quad;
    if (quad == null) return;
    final at = quad.points[i];
    final moved = quad.withPoint(
      i,
      Pt(
        (at.x + dx).clamp(0, _width - 1.0),
        (at.y + dy).clamp(0, _height - 1.0),
      ),
    );
    if (!moved.isConvex) return;
    _stopCountdown();
    setState(() => _quad = moved);
  }

  Widget _editor(BoxConstraints box) {
    final quad = _quad!;
    final scale = [
      box.maxWidth / _width,
      box.maxHeight / _height,
    ].reduce((a, b) => a < b ? a : b);
    final size = Size(_width * scale, _height * scale);
    final relative = quad.scaleXY(1 / _width, 1 / _height);
    return Center(
      child: SizedBox.fromSize(
        size: size,
        child: GestureDetector(
          onPanStart: (d) {
            var best = 0;
            var distance = double.infinity;
            for (var i = 0; i < 4; i++) {
              final p = relative.points[i];
              final dx = p.x * size.width - d.localPosition.dx;
              final dy = p.y * size.height - d.localPosition.dy;
              final dd = dx * dx + dy * dy;
              if (dd < distance) {
                distance = dd;
                best = i;
              }
            }
            _dragging = distance < kMinTapTarget * kMinTapTarget * 4
                ? best
                : null;
          },
          onPanUpdate: (d) {
            final i = _dragging;
            if (i == null) return;
            final x = (d.localPosition.dx / scale).clamp(0, _width - 1.0);
            final y = (d.localPosition.dy / scale).clamp(0, _height - 1.0);
            final moved = quad.withPoint(i, Pt(x.toDouble(), y.toDouble()));
            if (moved.isConvex) setState(() => _quad = moved);
          },
          onPanEnd: (_) => _dragging = null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(widget.photo, fit: BoxFit.fill, cacheWidth: 1600),
              CustomPaint(
                painter: _OutlinePainter(
                  relative,
                  Theme.of(context).colorScheme.primary,
                  handles: true,
                ),
              ),
              for (final (i, name) in const [
                'Top left',
                'Top right',
                'Bottom right',
                'Bottom left',
              ].indexed)
                Positioned(
                  left: relative.points[i].x * size.width - kMinTapTarget / 2,
                  top: relative.points[i].y * size.height - kMinTapTarget / 2,
                  child: _Corner(
                    name: name,
                    onMove: (dx, dy) =>
                        _moveCorner(i, dx * _width / 100, dy * _height / 100),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _stopCountdown(),
    child: _scaffold(context),
  );

  Widget _scaffold(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _countdown != null
            ? 'Saving in $_secondsLeft s · touch to adjust'
            : _found
            ? 'Check page'
            : 'Mark the page',
      ),
      actions: [
        IconButton(
          tooltip: 'Black and white',
          isSelected: _filter,
          icon: const Icon(AppIcons.viewFilter),
          onPressed: _quad == null ? null : _togglePreview,
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Center(
        heightFactor: 1,
        child: Container(
          width: kSheetMaxWidth,
          padding: const EdgeInsets.all(kSpace16),
          child: FilledButton.icon(
            icon: const Icon(AppIcons.accept),
            label: const Text('Save page'),
            onPressed: _quad == null || _saving ? null : _save,
          ),
        ),
      ),
    ),
    body: SafeArea(
      child: _error != null
          ? AppEmptyState.error(
              title: 'Not a photo',
              hint: 'This file could not be read as an image.',
              details: '$_error',
            )
          : _quad == null || _saving || (_filter && _preview == null)
          ? const Center(child: LoadingIndicator())
          : _filter
          ? InteractiveViewer(
              maxScale: 6,
              child: Center(child: Image.memory(_preview!)),
            )
          : Padding(
              padding: const EdgeInsets.all(kSpace16),
              child: LayoutBuilder(builder: (_, box) => _editor(box)),
            ),
    ),
  );
}
