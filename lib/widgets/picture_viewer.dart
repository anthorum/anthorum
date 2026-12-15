import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'constants.dart';

/// [label] with its keyboard keys on a desktop; phones show the label
/// only (DS.18).
String withKeys(String label, String keys) => switch (defaultTargetPlatform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => '$label ($keys)',
  _ => label,
};

/// How a picture is fitted into its viewer.
enum PictureFit {
  page('Fit page', 'Alt+0'),
  width('Fit width', 'Alt+W'),
  height('Fit height', 'Alt+H'),
  actual('100%', 'Alt+1'),
  text('Crop to text', 'Alt+T'),
  center('Center', 'Alt+C');

  const PictureFit(this.label, this.keys);
  final String label;
  final String keys;
}

/// What the viewer shows: a fit to apply (or the matrix a person zoomed
/// and panned to), the quarter turns, and whether it is pinned. A pinned
/// view carries over to the next picture (DS.18).
@immutable
class PictureView {
  const PictureView({
    this.fit = PictureFit.page,
    this.matrix,
    this.turns = 0,
    this.pinned = false,
    this.stamp = 0,
  });

  final PictureFit? fit;
  final Matrix4? matrix;
  final int turns;
  final bool pinned;

  /// Changes on every request, so the same fit can be applied again.
  final int stamp;

  PictureView withFit(PictureFit fit) =>
      PictureView(fit: fit, turns: turns, pinned: pinned, stamp: stamp + 1);

  PictureView rotated() => PictureView(
    fit: PictureFit.page,
    turns: (turns + 1) % 4,
    pinned: pinned,
    stamp: stamp + 1,
  );

  PictureView withPinned(bool pinned) => PictureView(
    fit: fit,
    matrix: matrix,
    turns: turns,
    pinned: pinned,
    stamp: stamp,
  );

  PictureView moved(Matrix4 matrix) => PictureView(
    fit: null,
    matrix: matrix,
    turns: turns,
    pinned: pinned,
    stamp: stamp,
  );

  /// The view for the next picture: kept when pinned, else a fresh fit.
  PictureView next() => pinned
      ? PictureView(
          fit: fit,
          matrix: matrix,
          turns: turns,
          pinned: true,
          stamp: stamp + 1,
        )
      : PictureView(stamp: stamp + 1);
}

/// [r] (fractions of an image) turned a quarter clockwise.
Rect _turnRect(Rect r) =>
    Rect.fromLTRB(1 - r.bottom, r.left, 1 - r.top, r.right);

/// The matrix that shows [fit] of a picture of [image] pixels drawn
/// contained in [viewport], with [text] (fractions) for Crop to text and
/// [current] for Center and 100%.
Matrix4 pictureFitMatrix(
  PictureFit fit, {
  required Size viewport,
  required Size image,
  Rect? text,
  Matrix4? current,
  double devicePixelRatio = 1,
}) {
  final vw = viewport.width, vh = viewport.height;
  if (vw <= 0 || vh <= 0 || image.isEmpty) return Matrix4.identity();
  final contain = math.min(vw / image.width, vh / image.height);
  final drawn = Size(image.width * contain, image.height * contain);
  final ox = (vw - drawn.width) / 2, oy = (vh - drawn.height) / 2;
  Matrix4 at(double s, double tx, double ty) {
    // Keep the picture inside the viewer where it is larger than it.
    double clamp(double t, double size) =>
        s * size <= size ? (size - s * size) / 2 : t.clamp(size - s * size, 0);
    return Matrix4.identity()
      ..translateByDouble(clamp(tx, vw), clamp(ty, vh), 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  final scale = current?.getMaxScaleOnAxis() ?? 1;
  switch (fit) {
    case PictureFit.page:
      return Matrix4.identity();
    case PictureFit.width:
      final s = math.max(1.0, vw / drawn.width);
      return at(s, -s * ox, -s * oy);
    case PictureFit.height:
      final s = math.max(1.0, vh / drawn.height);
      return at(s, vw / 2 - s * vw / 2, -s * oy);
    case PictureFit.actual:
      final s = math.max(1.0, 1 / (contain * devicePixelRatio));
      return at(s, vw / 2 - s * vw / 2, vh / 2 - s * vh / 2);
    case PictureFit.center:
      return at(scale, vw / 2 - scale * vw / 2, vh / 2 - scale * vh / 2);
    case PictureFit.text:
      final box = text;
      if (box == null) return Matrix4.identity();
      final rect = Rect.fromLTWH(
        ox + box.left * drawn.width,
        oy + box.top * drawn.height,
        box.width * drawn.width,
        box.height * drawn.height,
      );
      final s = math.max(1.0, math.min(vw / rect.width, vh / rect.height));
      return at(s, vw / 2 - s * rect.center.dx, vh / 2 - s * rect.center.dy);
  }
}

/// A picture that zooms (pinch, wheel, double click), with a row of view
/// tools on it: one Fit menu (page, width, height, 100%, crop to text,
/// center), Rotate and Pin, and a navigator in the corner while zoomed
/// that shows (and moves) the part in view (DS.18).
class PictureViewer extends StatefulWidget {
  const PictureViewer({
    super.key,
    required this.picture,
    required this.view,
    this.imageSize,
    this.textBox,
    this.tools = const [],
  });

  /// Builds the picture, drawn contained (BoxFit.contain); built twice
  /// while zoomed, once more for the navigator.
  final Widget Function() picture;
  final ValueNotifier<PictureView> view;

  /// The picture's size in pixels, before turning; null hides the fits that
  /// need it.
  final Size? imageSize;

  /// Where the writing is, as fractions of the picture.
  final Rect? textBox;

  /// More buttons at the end of the tool row.
  final List<Widget> tools;

  @override
  State<PictureViewer> createState() => _PictureViewerState();
}

class _PictureViewerState extends State<PictureViewer> {
  final _transform = TransformationController();
  Offset _tap = Offset.zero;
  Size _viewport = Size.zero;
  Object? _applied;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Size? get _image {
    final size = widget.imageSize;
    if (size == null) return null;
    return widget.view.value.turns.isOdd ? size.flipped : size;
  }

  Rect? get _text {
    var box = widget.textBox;
    if (box == null) return null;
    for (var i = 0; i < widget.view.value.turns; i++) {
      box = _turnRect(box!);
    }
    return box;
  }

  /// Applies the view's fit or matrix once per change of view, picture or
  /// viewer size; after the frame, as the viewer listens to the matrix.
  void _sync(PictureView view) {
    final key = (
      view.stamp,
      view.fit,
      _viewport,
      widget.imageSize,
      widget.textBox,
    );
    if (key == _applied || _viewport.isEmpty) return;
    _applied = key;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final fit = view.fit;
      final image = _image;
      if (fit == null) {
        _transform.value = view.matrix ?? Matrix4.identity();
      } else if (image != null || fit == PictureFit.page) {
        _transform.value = pictureFitMatrix(
          fit,
          viewport: _viewport,
          image: image ?? _viewport,
          text: _text,
          current: _transform.value,
          devicePixelRatio: dpr,
        );
      }
    });
  }

  void _moved() =>
      widget.view.value = widget.view.value.moved(_transform.value.clone());

  void _toggleZoom() {
    if (_transform.value.getMaxScaleOnAxis() > 1.01) {
      _transform.value = Matrix4.identity();
    } else {
      const scale = 3.0;
      _transform.value = Matrix4.identity()
        ..translateByDouble(
          -_tap.dx * (scale - 1),
          -_tap.dy * (scale - 1),
          0,
          1,
        )
        ..scaleByDouble(scale, scale, 1, 1);
    }
    _moved();
  }

  Widget _turned(Widget child, int turns) =>
      turns == 0 ? child : RotatedBox(quarterTurns: turns, child: child);

  Widget _tools(PictureView view) {
    final fits = [
      for (final fit in PictureFit.values)
        if (widget.imageSize != null ||
            fit == PictureFit.page ||
            fit == PictureFit.center)
          if (fit != PictureFit.text || widget.textBox != null) fit,
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<PictureFit>(
          key: const ValueKey('picture-fit'),
          tooltip: 'Fit',
          onSelected: (fit) => widget.view.value = view.withFit(fit),
          itemBuilder: (_) => [
            for (final fit in fits)
              PopupMenuItem(
                value: fit,
                child: Text(withKeys(fit.label, fit.keys)),
              ),
          ],
          icon: const Icon(AppIcons.viewFit),
          style: IconButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
          ),
        ),
        const SizedBox(width: kSpace4),
        IconButton.filledTonal(
          tooltip: withKeys('Rotate', 'Alt+R'),
          icon: const Icon(AppIcons.rotate),
          onPressed: () => widget.view.value = view.rotated(),
        ),
        const SizedBox(width: kSpace4),
        IconButton.filledTonal(
          tooltip: view.pinned
              ? withKeys('Unpin the view', 'Alt+P')
              : withKeys('Pin the view for the next scans', 'Alt+P'),
          isSelected: view.pinned,
          icon: const Icon(AppIcons.pin),
          selectedIcon: const Icon(AppIcons.pinned),
          onPressed: () => widget.view.value = view.withPinned(!view.pinned),
        ),
        for (final tool in widget.tools) ...[
          const SizedBox(width: kSpace4),
          tool,
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<PictureView>(
      valueListenable: widget.view,
      builder: (context, view, _) => LayoutBuilder(
        builder: (context, box) {
          _viewport = box.biggest;
          _sync(view);
          return ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onDoubleTapDown: (d) => _tap = d.localPosition,
                  onDoubleTap: _toggleZoom,
                  child: InteractiveViewer(
                    transformationController: _transform,
                    maxScale: 12,
                    onInteractionEnd: (_) => _moved(),
                    child: SizedBox.expand(
                      child: _turned(widget.picture(), view.turns),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.all(kSpace8),
                    child: _tools(view),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(kSpace8),
                    child: _Navigator(
                      transform: _transform,
                      viewport: _viewport,
                      onMoved: _moved,
                      child: _turned(widget.picture(), view.turns),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The whole picture, small, with the part in view outlined; shown while
/// zoomed in. A tap or drag on it moves the view there.
class _Navigator extends StatelessWidget {
  const _Navigator({
    required this.transform,
    required this.viewport,
    required this.onMoved,
    required this.child,
  });

  final TransformationController transform;
  final Size viewport;
  final VoidCallback onMoved;
  final Widget child;

  static const double width = 120;

  void _moveTo(Offset local) {
    final k = viewport.width / width;
    final s = transform.value.getMaxScaleOnAxis();
    final p = local * k;
    double clamp(double t, double size) => t.clamp(size - s * size, 0);
    transform.value = Matrix4.identity()
      ..translateByDouble(
        clamp(viewport.width / 2 - s * p.dx, viewport.width),
        clamp(viewport.height / 2 - s * p.dy, viewport.height),
        0,
        1,
      )
      ..scaleByDouble(s, s, 1, 1);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Matrix4>(
    valueListenable: transform,
    builder: (context, matrix, _) {
      if (viewport.isEmpty ||
          matrix.getMaxScaleOnAxis() < 1.05 ||
          viewport.width < width * 3) {
        return const SizedBox.shrink();
      }
      final scheme = Theme.of(context).colorScheme;
      final height = width * viewport.height / viewport.width;
      return GestureDetector(
        key: const ValueKey('picture-navigator'),
        onPanDown: (d) => _moveTo(d.localPosition),
        onPanUpdate: (d) => _moveTo(d.localPosition),
        onPanEnd: (_) => onMoved(),
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: scheme.surface,
            border: Border.all(color: scheme.outline),
            borderRadius: BorderRadius.circular(kRadiusSmall),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            foregroundPainter: _InViewPainter(matrix, viewport, scheme.primary),
            child: IgnorePointer(child: child),
          ),
        ),
      );
    },
  );
}

class _InViewPainter extends CustomPainter {
  _InViewPainter(this.matrix, this.viewport, this.color);
  final Matrix4 matrix;
  final Size viewport;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = matrix.getMaxScaleOnAxis();
    final t = matrix.getTranslation();
    final k = size.width / viewport.width;
    final rect = Rect.fromLTWH(
      -t.x / s * k,
      -t.y / s * k,
      viewport.width / s * k,
      viewport.height / s * k,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_InViewPainter old) =>
      old.matrix != matrix || old.viewport != viewport;
}
