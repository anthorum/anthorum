import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

/// A small grey frame from the camera, upright, for page detection.
class GrayFrame {
  const GrayFrame(this.gray, this.width, this.height);
  final Uint8List gray;
  final int width;
  final int height;
}

/// What the Scan screen needs from a camera; tests pass a fake.
abstract class ScanCamera {
  Future<void> start();

  /// The live picture, upright.
  Widget preview();

  /// Small grey frames, a few per second.
  Stream<GrayFrame> get frames;

  /// A full photo (JPEG), upright as the device stores it.
  Future<Uint8List> takePicture();
  Future<void> dispose();
}

/// Phones and tablets have a camera plugin; desktops import photos instead.
bool get scanCameraAvailable => Platform.isAndroid || Platform.isIOS;

/// The back camera through the camera plugin.
class PluginScanCamera implements ScanCamera {
  CameraController? _controller;
  final _frames = StreamController<GrayFrame>.broadcast();
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  bool _streaming = false;

  @override
  Stream<GrayFrame> get frames => _frames.stream;

  @override
  Future<void> start() async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) throw StateError('No camera on this device');
    final back = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      back,
      // 2160p: at 1080p a page is ~800 px wide, below the flat page's 1240 px.
      ResolutionPreset.ultraHigh,
      enableAudio: false,
      imageFormatGroup: Platform.isIOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420,
    );
    _controller = controller;
    await controller.initialize();
    await _startStream();
  }

  Future<void> _startStream() async {
    final controller = _controller;
    if (controller == null || _streaming) return;
    _streaming = true;
    await controller.startImageStream((image) {
      final now = DateTime.now();
      if (now.difference(_last) < const Duration(milliseconds: 250)) return;
      _last = now;
      _frames.add(_gray(image, controller.description.sensorOrientation));
    });
  }

  /// The luminance plane, shrunk to about 240 px and turned upright.
  static GrayFrame _gray(CameraImage image, int sensorDegrees) {
    final plane = image.planes.first;
    final bgra = image.format.group == ImageFormatGroup.bgra8888;
    final step = math.max(1, math.max(image.width, image.height) ~/ 240);
    final w = image.width ~/ step, h = image.height ~/ step;
    final turns = Platform.isAndroid ? (sensorDegrees ~/ 90) % 4 : 0;
    final ow = turns.isOdd ? h : w, oh = turns.isOdd ? w : h;
    final out = Uint8List(ow * oh);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final sx = x * step, sy = y * step;
        final v = bgra
            ? plane.bytes[sy * plane.bytesPerRow + sx * 4 + 1]
            : plane.bytes[sy * plane.bytesPerRow + sx];
        final (tx, ty) = switch (turns) {
          1 => (h - 1 - y, x),
          2 => (w - 1 - x, h - 1 - y),
          3 => (y, w - 1 - x),
          _ => (x, y),
        };
        out[ty * ow + tx] = v;
      }
    }
    return GrayFrame(out, ow, oh);
  }

  @override
  Widget preview() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    return AspectRatio(
      aspectRatio: 1 / controller.value.aspectRatio,
      child: CameraPreview(controller),
    );
  }

  @override
  Future<Uint8List> takePicture() async {
    final controller = _controller!;
    if (_streaming) {
      await controller.stopImageStream();
      _streaming = false;
    }
    try {
      final file = await controller.takePicture();
      return await file.readAsBytes();
    } finally {
      await _startStream();
    }
  }

  @override
  Future<void> dispose() async {
    await _frames.close();
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    if (_streaming) await controller.stopImageStream();
    await controller.dispose();
  }
}
