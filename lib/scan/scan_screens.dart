import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:tylog_core/tylog_core.dart';
import 'package:tylog_scan/tylog_scan.dart';

import '../widgets/app_icons.dart';
import '../widgets/constants.dart';
import '../widgets/ds/app_empty_state.dart';
import '../widgets/ds/app_section.dart';
import '../widgets/ds/app_tile.dart';
import '../widgets/loading.dart';
import '../widgets/snack.dart';
import 'scan_camera.dart';

/// Digitisation extension (DS.3–DS.8): collections of paper scans in this
/// vault. Plan: docs/plans/2026-12-14-digitisation-extension-plan.md.
class DigitisationScreen extends StatefulWidget {
  const DigitisationScreen({
    super.key,
    required this.storage,
    this.pickPhotos,
    this.cameraFactory,
  });

  final VaultStorage storage;

  /// Photos to import (JPEG/PNG bytes); null hides Import.
  final Future<List<Uint8List>> Function()? pickPhotos;

  /// The camera for the Scan screen; null hides Scan (desktops).
  final ScanCamera Function()? cameraFactory;

  @override
  State<DigitisationScreen> createState() => _DigitisationScreenState();
}

String scanCountsLine(Map<String, int> counts) {
  final total = counts.values.fold(0, (a, b) => a + b);
  if (total == 0) return 'No scans yet';
  const order = ['new', 'read', 'reviewed', 'sent', 'skip'];
  const names = {'skip': 'skipped'};
  return [
    '$total ${total == 1 ? 'scan' : 'scans'}',
    for (final key in order)
      if ((counts[key] ?? 0) > 0) '${counts[key]} ${names[key] ?? key}',
  ].join(' · ');
}

class _DigitisationScreenState extends State<DigitisationScreen> {
  late final archive = ScanArchive(widget.storage);
  List<(ScanCollection, Map<String, int>)>? _collections;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final list = <(ScanCollection, Map<String, int>)>[];
    for (final collection in await archive.collections()) {
      list.add((collection, await archive.counts(collection.id)));
    }
    if (mounted) setState(() => _collections = list);
  }

  Future<void> _newCollection() async {
    final made = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const NewCollectionDialog(),
    );
    if (made == null) return;
    try {
      final collection = await archive.createCollection(made.$1, type: made.$2);
      await _load();
      if (mounted) await _open(collection);
    } catch (error) {
      if (mounted) {
        showSnack(context, 'Could not create the collection: $error');
      }
    }
  }

  Future<void> _open(ScanCollection collection) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CollectionScreen(
          archive: archive,
          collection: collection,
          pickPhotos: widget.pickPhotos,
          cameraFactory: widget.cameraFactory,
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final collections = _collections;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Digitisation'),
        actions: [
          IconButton(
            tooltip: 'New collection',
            icon: const Icon(Icons.add),
            onPressed: _newCollection,
          ),
        ],
      ),
      body: SafeArea(
        child: collections == null
            ? const Center(child: LoadingIndicator())
            : collections.isEmpty
            ? AppEmptyState(
                icon: AppIcons.scan,
                title: 'No collections yet',
                hint:
                    'A collection holds the scans of one kind of paper, '
                    'such as the lab loan forms.',
                primaryAction: FilledButton(
                  onPressed: _newCollection,
                  child: const Text('New collection'),
                ),
              )
            : ListView(
                padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                children: [
                  AppSection(
                    title: 'Collections',
                    divider: false,
                    children: [
                      for (final (collection, counts) in collections)
                        AppTile(
                          icon: collection.readsLoanForms
                              ? AppIcons.lab
                              : AppIcons.scan,
                          title: collection.name,
                          subtitle: scanCountsLine(counts),
                          onTap: () => _open(collection),
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

/// Name and type of a new collection.
class NewCollectionDialog extends StatefulWidget {
  const NewCollectionDialog({super.key});

  @override
  State<NewCollectionDialog> createState() => _NewCollectionDialogState();
}

class _NewCollectionDialogState extends State<NewCollectionDialog> {
  final _name = TextEditingController();
  String _type = 'loan-form';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final name = _name.text.trim();
    if (name.isEmpty || scanCollectionSlug(name).isEmpty) return;
    Navigator.pop(context, (name, _type));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New collection'),
    content: SizedBox(
      width: double.maxFinite,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Name',
              border: kFieldBorder,
            ),
            onSubmitted: (_) => _create(),
          ),
          const SizedBox(height: kSpace16),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'loan-form', label: Text('Loan forms')),
              ButtonSegment(value: 'paper', label: Text('Any paper')),
            ],
            selected: {_type},
            onSelectionChanged: (value) => setState(() => _type = value.first),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _create, child: const Text('Create')),
    ],
  );
}

String scanTitle(ScanRecord record) {
  final name = record.fields['name'];
  if (name is String && name.trim().isNotEmpty) return name.trim();
  if (record.source case final source?) return source;
  final c = record.created;
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Scan ${c.year}-${two(c.month)}-${two(c.day)} ${two(c.hour)}:${two(c.minute)}';
}

String scanStatusLine(ScanRecord record) => switch (record) {
  ScanRecord(skip: final reason?) => 'Skipped: $reason',
  ScanRecord(status: ScanStatus.fresh) => 'Waiting for the reader',
  ScanRecord(status: ScanStatus.read) => 'Read, check it',
  ScanRecord(status: ScanStatus.reviewed) => 'Reviewed',
  ScanRecord(status: ScanStatus.sent) => 'Sent to the lab archive',
};

/// One collection: its scans, newest first, with Scan and Import.
class CollectionScreen extends StatefulWidget {
  const CollectionScreen({
    super.key,
    required this.archive,
    required this.collection,
    this.pickPhotos,
    this.cameraFactory,
  });

  final ScanArchive archive;
  final ScanCollection collection;
  final Future<List<Uint8List>> Function()? pickPhotos;
  final ScanCamera Function()? cameraFactory;

  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  List<ScanRecord>? _scans;
  final _thumbs = <String, Uint8List?>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final scans = await widget.archive.scans(widget.collection.id);
    if (mounted) setState(() => _scans = scans);
  }

  Future<Uint8List?> _thumb(ScanRecord record) async {
    if (_thumbs.containsKey(record.id)) return _thumbs[record.id];
    try {
      return _thumbs[record.id] = await widget.archive.storage.readBytes(
        scanPagePath(record.collection, record.id),
      );
    } catch (_) {
      return _thumbs[record.id] = null;
    }
  }

  final _storing = <Future<void>>{};

  Future<void> _save(PendingScan pending) {
    late final Future<void> job;
    job = () async {
      final result = await pending.result;
      await widget.archive.addScan(
        widget.collection,
        original: result.original,
        page: result.page,
      );
    }().whenComplete(() => _storing.remove(job));
    _storing.add(job);
    return job;
  }

  Future<void> _scan() async {
    final factory = widget.cameraFactory;
    if (factory == null) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CaptureScreen(camera: factory(), onSave: _save),
      ),
    );
    // Pages taken last may still be flattening.
    await Future.wait(_storing.toList()).catchError((_) => <void>[]);
    await _load();
  }

  Future<void> _import() async {
    final photos = await widget.pickPhotos?.call() ?? const [];
    var saved = 0;
    for (final photo in photos) {
      if (!mounted) return;
      final pending = await Navigator.push<PendingScan>(
        context,
        MaterialPageRoute(builder: (_) => PageCheckScreen(photo: photo)),
      );
      if (pending == null) break;
      await _save(pending);
      saved++;
    }
    await _load();
    if (mounted && saved > 0) {
      showSnack(context, '$saved ${saved == 1 ? 'page' : 'pages'} saved');
    }
  }

  Future<void> _review(ScanRecord record) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ScanReviewScreen(
          archive: widget.archive,
          collection: widget.collection,
          record: record,
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scans = _scans;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.collection.name),
        actions: [
          if (widget.pickPhotos != null)
            IconButton(
              tooltip: 'Import photos',
              icon: const Icon(AppIcons.photoImport),
              onPressed: _import,
            ),
          if (widget.cameraFactory != null)
            IconButton(
              tooltip: 'Scan',
              icon: const Icon(AppIcons.scan),
              onPressed: _scan,
            ),
        ],
      ),
      body: SafeArea(
        child: scans == null
            ? const Center(child: LoadingIndicator())
            : scans.isEmpty
            ? AppEmptyState(
                icon: AppIcons.scan,
                title: 'No scans yet',
                hint: widget.cameraFactory != null
                    ? 'Scan a page with the camera; the page is found and flattened for you.'
                    : 'Import photos of the pages; each is found and flattened for you.',
              )
            : ListView.builder(
                itemCount: scans.length,
                itemBuilder: (context, i) {
                  final record = scans[i];
                  return ListTile(
                    key: ValueKey(record.id),
                    leading: SizedBox.square(
                      dimension: kMinTapTarget,
                      child: FutureBuilder<Uint8List?>(
                        future: _thumb(record),
                        builder: (_, snap) => snap.data == null
                            ? const Icon(AppIcons.scan)
                            : Image.memory(
                                snap.data!,
                                fit: BoxFit.cover,
                                cacheWidth: 96,
                                gaplessPlayback: true,
                              ),
                      ),
                    ),
                    title: Text(scanTitle(record)),
                    subtitle: Text(scanStatusLine(record)),
                    onTap: () => _review(record),
                  );
                },
              ),
      ),
    );
  }
}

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

class _CaptureScreenState extends State<CaptureScreen> {
  StreamSubscription<GrayFrame>? _frames;
  final _live = AutoCapture();
  double? _frameAspect;
  bool _detecting = false;
  bool _torch = false;
  late int _saved = widget.initialSaved;
  bool _busy = false;
  bool _auto = true;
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
      if (mounted) setState(() {});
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
    try {
      final photo = await widget.camera.takePicture();
      if (!mounted) return;
      final pending = await Navigator.push<PendingScan>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              PageCheckScreen(photo: photo, hint: hint, hintAspect: hintAspect),
        ),
      );
      if (pending != null) unawaited(_store(pending));
    } catch (error) {
      if (mounted) showSnack(context, 'Could not take the page: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Flattening and storing run while the camera looks for the next page.
  Future<void> _store(PendingScan pending) async {
    try {
      await widget.onSave(pending);
      if (mounted) setState(() => _saved++);
    } catch (error) {
      if (mounted) showSnack(context, 'Could not save the page: $error');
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
        title: Text(_saved == 0 ? 'Scan' : 'Scan · $_saved saved'),
        actions: [
          IconButton(
            tooltip: _torch ? 'Flashlight on' : 'Flashlight off',
            isSelected: _torch,
            icon: const Icon(Icons.flashlight_off_outlined),
            selectedIcon: const Icon(Icons.flashlight_on_outlined),
            onPressed: _error == null ? _toggleTorch : null,
          ),
          IconButton(
            tooltip: _auto ? 'Auto capture on' : 'Auto capture off',
            isSelected: _auto,
            icon: const Icon(Icons.motion_photos_off_outlined),
            selectedIcon: const Icon(Icons.motion_photos_auto_outlined),
            onPressed: () => setState(() => _auto = !_auto),
          ),
        ],
      ),
      body: SafeArea(
        child: _error != null
            ? AppEmptyState.error(
                title: 'Camera unavailable',
                hint: 'Allow the camera for TyLog, or import photos instead.',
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

/// A page the reviewer accepted: the flat page is still being made (in an
/// isolate) while the camera goes on.
class PendingScan {
  const PendingScan(this.result);
  final Future<ScanResult> result;
}

/// Corners of the found page over the photo: drag to fix, then save the flat
/// page. The contrast button previews the black-and-white view (DS.6).
class PageCheckScreen extends StatefulWidget {
  const PageCheckScreen({
    super.key,
    required this.photo,
    this.hint,
    this.hintAspect,
  });

  final Uint8List photo;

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

  @override
  void initState() {
    super.initState();
    unawaited(_detect());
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
    } catch (error) {
      if (mounted) setState(() => _error = error);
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
    } catch (error) {
      if (!mounted) return;
      setState(() => _filter = false);
      showSnack(context, 'Could not make the black-and-white view: $error');
    }
  }

  /// Hands the page back at once; flattening and encoding (seconds on a
  /// phone at 2160p) finish in the background.
  void _save() {
    final quad = _quad, image = _image;
    if (quad == null || image == null || _saving) return;
    setState(() => _saving = true);
    Navigator.pop(
      context,
      PendingScan(_flattenPhoto(widget.photo, image, quad)),
    );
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
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_found ? 'Check page' : 'Mark the page'),
      actions: [
        IconButton(
          tooltip: 'Black and white',
          isSelected: _filter,
          icon: const Icon(AppIcons.viewFilter),
          onPressed: _quad == null ? null : _togglePreview,
        ),
        IconButton(
          tooltip: 'Save page',
          icon: const Icon(AppIcons.accept),
          onPressed: _quad == null || _saving ? null : _save,
        ),
      ],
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

/// The reader's fields beside the page: fix them, then mark the scan
/// reviewed or skip it (DS.8).
class ScanReviewScreen extends StatefulWidget {
  const ScanReviewScreen({
    super.key,
    required this.archive,
    required this.collection,
    required this.record,
  });

  final ScanArchive archive;
  final ScanCollection collection;
  final ScanRecord record;

  @override
  State<ScanReviewScreen> createState() => _ScanReviewScreenState();
}

/// `2 × Arduino Uno` lines <-> `[{text, qty}]`.
String linesToText(Object? lines) => [
  if (lines is List)
    for (final line in lines)
      if (line is Map && line['text'] is String)
        '${line['qty'] is num ? line['qty'] : 1} × ${line['text']}',
].join('\n');

List<Map<String, Object?>> linesFromText(String text) => [
  for (final raw in text.split('\n'))
    if (raw.trim().isNotEmpty)
      switch (RegExp(r'^\s*(\d{1,3})\s*[x×]?\s+(.+)$').firstMatch(raw)) {
        final m? when int.parse(m[1]!) > 0 => {
          'text': m[2]!.trim(),
          'qty': int.parse(m[1]!),
        },
        _ => {'text': raw.trim(), 'qty': 1},
      },
];

class _ScanReviewScreenState extends State<ScanReviewScreen> {
  static const _fields = [
    ('out_on', 'Taken on (YYYY-MM-DD)', 'dates'),
    ('back_on', 'Returned on (YYYY-MM-DD)', 'dates'),
    ('name', 'Name', 'name'),
    ('student_number', 'Student number', null),
    ('course', 'Course or project', null),
  ];

  late ScanRecord record = widget.record;
  final _controllers = <String, TextEditingController>{};
  final _lines = TextEditingController();
  final _notes = TextEditingController();
  Map<String, double> _confidence = const {};
  Uint8List? _page;
  Uint8List? _filtered;
  bool _filter = false;
  bool _loading = true;
  bool _saving = false;

  bool get _form => widget.collection.readsLoanForms;
  bool get _locked => record.status == ScanStatus.sent;

  @override
  void initState() {
    super.initState();
    for (final (key, _, _) in _fields) {
      _controllers[key] = TextEditingController();
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _lines.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final reading = await widget.archive.reading(record);
    Uint8List? page;
    try {
      page = await widget.archive.storage.readBytes(
        scanPagePath(record.collection, record.id),
      );
    } catch (_) {}
    // A reviewed scan shows its reviewed fields; otherwise the reader's.
    final reviewed =
        record.status == ScanStatus.reviewed ||
        record.status == ScanStatus.sent;
    final fields = reviewed || reading == null ? record.fields : reading.fields;
    for (final (key, _, _) in _fields) {
      final v = fields[key];
      _controllers[key]!.text = v == null ? '' : '$v';
    }
    _lines.text = linesToText(fields['lines']);
    final notes = _form ? fields['notes'] : (record.text ?? reading?.text);
    _notes.text = notes is String ? notes : '';
    if (!mounted) return;
    setState(() {
      _page = page;
      _confidence = reviewed ? const {} : reading?.confidence ?? const {};
      _loading = false;
    });
  }

  Future<void> _toggleFilter() async {
    if (_filter || _page == null) {
      setState(() => _filter = false);
      return;
    }
    setState(() => _filter = true);
    if (_filtered != null) return;
    final page = _page!;
    final bytes = await Isolate.run(
      () => encodeJpeg(
        filteredPage(decodePhoto(page), const ViewFilter()),
        quality: 85,
      ),
    );
    if (mounted) setState(() => _filtered = bytes);
  }

  Map<String, Object?> _collect() {
    String? text(String key) {
      final v = _controllers[key]!.text.trim();
      return v.isEmpty ? null : v;
    }

    return {
      for (final (key, _, _) in _fields) key: text(key),
      'lines': linesFromText(_lines.text),
      'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    };
  }

  Future<void> _markReviewed() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      record = _form
          ? await widget.archive.review(record, fields: _collect())
          : await widget.archive.review(
              record,
              fields: const {},
              text: _notes.text.trim(),
            );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, 'Could not save the review: $error');
      }
    }
  }

  Future<void> _skip(String reason) async {
    try {
      record = await widget.archive.setSkip(record, reason);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) showSnack(context, 'Could not skip: $error');
    }
  }

  String? _check(String? key) => key != null && (_confidence[key] ?? 1) < 0.8
      ? 'Check: read with low confidence'
      : null;

  @override
  Widget build(BuildContext context) {
    final page = _filter ? _filtered : _page;
    return Scaffold(
      appBar: AppBar(
        title: Text(scanTitle(record)),
        actions: [
          IconButton(
            tooltip: 'Black and white',
            isSelected: _filter,
            icon: const Icon(AppIcons.viewFilter),
            onPressed: _page == null ? null : _toggleFilter,
          ),
          if (!_locked)
            PopupMenuButton<String>(
              tooltip: 'Skip',
              icon: const Icon(AppIcons.skip),
              onSelected: _skip,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'not a form', child: Text('Not a form')),
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                PopupMenuItem(value: 'unreadable', child: Text('Unreadable')),
              ],
            ),
          if (!_locked)
            IconButton(
              tooltip: 'Mark reviewed',
              icon: const Icon(AppIcons.accept),
              onPressed: _loading || _saving ? null : _markReviewed,
            ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: LoadingIndicator())
            : ListView(
                padding: const EdgeInsets.all(kSpace16),
                children: [
                  Text(
                    scanStatusLine(record),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: kSpace8),
                  SizedBox(
                    height: MediaQuery.sizeOf(context).height * 0.45,
                    child: page == null
                        ? Center(
                            child: _filter
                                ? const LoadingIndicator()
                                : const Icon(AppIcons.scan),
                          )
                        : InteractiveViewer(
                            maxScale: 6,
                            child: Image.memory(page, gaplessPlayback: true),
                          ),
                  ),
                  const SizedBox(height: kSpace16),
                  if (_form)
                    for (final (key, label, confidence) in _fields)
                      Padding(
                        padding: const EdgeInsets.only(bottom: kSpace12),
                        child: TextField(
                          controller: _controllers[key],
                          readOnly: _locked,
                          decoration: InputDecoration(
                            labelText: label,
                            helperText: _check(confidence),
                          ),
                        ),
                      ),
                  if (_form)
                    Padding(
                      padding: const EdgeInsets.only(bottom: kSpace12),
                      child: TextField(
                        controller: _lines,
                        readOnly: _locked,
                        minLines: 2,
                        maxLines: null,
                        decoration: InputDecoration(
                          labelText: 'Items, one per line (2 × Arduino)',
                          helperText: _check('lines'),
                        ),
                      ),
                    ),
                  TextField(
                    controller: _notes,
                    readOnly: _locked,
                    minLines: _form ? 1 : 6,
                    maxLines: null,
                    decoration: InputDecoration(
                      labelText: _form ? 'Notes' : 'Text of the page',
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
