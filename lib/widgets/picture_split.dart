import 'package:material_ui/material_ui.dart';

import 'constants.dart';

/// From this width a picture and its details sit side by side.
const double kPictureSplitWidth = 720;

/// A picture beside its details on a wide window: the picture on the left at
/// full height, the details on the right. Shared by the screenshot view and
/// the scan review so both read the same way (DS.16).
class PictureSplit extends StatelessWidget {
  const PictureSplit({super.key, required this.picture, required this.details});

  final Widget picture;
  final List<Widget> details;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(flex: 2, child: picture),
      const VerticalDivider(width: 1),
      Expanded(
        flex: 3,
        child: ListView(
          padding: const EdgeInsets.all(kSpace16),
          children: details,
        ),
      ),
    ],
  );
}

/// A picture that zooms: pinch, mouse wheel, or a double tap (or double
/// click) to zoom in where it was tapped and back out.
class ZoomablePicture extends StatefulWidget {
  const ZoomablePicture({super.key, required this.child, this.maxScale = 8});

  final Widget child;
  final double maxScale;

  @override
  State<ZoomablePicture> createState() => _ZoomablePictureState();
}

class _ZoomablePictureState extends State<ZoomablePicture> {
  final _transform = TransformationController();
  Offset _tap = Offset.zero;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    if (_transform.value.getMaxScaleOnAxis() > 1.01) {
      _transform.value = Matrix4.identity();
      return;
    }
    const scale = 3.0;
    _transform.value = Matrix4.identity()
      ..translateByDouble(-_tap.dx * (scale - 1), -_tap.dy * (scale - 1), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: GestureDetector(
      onDoubleTapDown: (d) => _tap = d.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        maxScale: widget.maxScale,
        child: SizedBox.expand(child: widget.child),
      ),
    ),
  );
}
