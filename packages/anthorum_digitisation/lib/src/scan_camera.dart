import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_scan/anthorum_scan.dart' show detectionSide;
import 'package:anthorum_ui/diagnostics/app_log.dart';

/// A small frame from the camera, upright, for page detection: luma plus,
/// when the camera gives colour, the chroma planes (Cb, Cr) at the same size.
class GrayFrame {
  const GrayFrame(this.gray, this.width, this.height, {this.cb, this.cr});
  final Uint8List gray;
  final Uint8List? cb;
  final Uint8List? cr;
  final int width;
  final int height;
}

/// What the Scan screen needs from a camera; tests pass a fake.
abstract class ScanCamera {
  Future<void> start();

  /// The live picture, upright.
  Widget preview();

  /// Small frames, about [detectionSide] px on the long side, several per
  /// second.
  Stream<GrayFrame> get frames;

  /// A full photo (JPEG), upright as the device stores it. The camera then
  /// rests (no preview, no frames) until [resume]: the page is checked on
  /// another screen, and a phone on a stand warms up less.
  Future<Uint8List> takePicture();

  Future<void> resume();

  /// Turns the flashlight on or off; false when the camera has none.
  Future<bool> setTorch(bool on);

  /// Zoom levels to step through (1, 2, 3, 5 within the camera's range);
  /// fewer than two means no zoom. Called after [start]. On phones with a
  /// telephoto lens behind one logical camera, the phone switches to that
  /// lens itself at its optical level (2x, 3x), so the page stays sharp.
  Future<List<double>> zoomSteps();

  Future<void> setZoom(double level);
  Future<void> dispose();
}

/// Phones and tablets have a camera plugin; desktops import photos instead.
bool get scanCameraAvailable => Platform.isAndroid || Platform.isIOS;

/// The back camera through the camera plugin.
class PluginScanCamera implements ScanCamera {
  PluginScanCamera({this.cameras = availableCameras});

  final Future<List<CameraDescription>> Function() cameras;
  CameraController? _controller;

  /// The screen may close before the phone names its cameras.
  bool _disposed = false;
  final _frames = StreamController<GrayFrame>.broadcast();
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  bool _streaming = false;

  @override
  Stream<GrayFrame> get frames => _frames.stream;

  @override
  Future<void> start() async {
    final cameras = await this.cameras();
    if (_disposed) return;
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
      // About 4 frames a second is enough to find a still page; more only
      // heats the phone (each frame starts a detection isolate).
      if (now.difference(_last) < const Duration(milliseconds: 250)) return;
      _last = now;
      _frames.add(_small(image, controller.description.sensorOrientation));
    });
  }

  /// The frame shrunk to about [detectionSide] px and turned upright: luma
  /// averaged over four samples per small pixel (less noise, so a white
  /// page's faint edge survives), chroma sampled once (it is smooth).
  static GrayFrame _small(CameraImage image, int sensorDegrees) {
    final bgra = image.format.group == ImageFormatGroup.bgra8888;
    final step = math.max(
      1,
      math.max(image.width, image.height) ~/ detectionSide,
    );
    final w = image.width ~/ step, h = image.height ~/ step;
    final turns = Platform.isAndroid ? (sensorDegrees ~/ 90) % 4 : 0;
    final ow = turns.isOdd ? h : w, oh = turns.isOdd ? w : h;
    final luma = Uint8List(ow * oh);
    final hasChroma = bgra || image.planes.length >= 3;
    final cb = hasChroma ? Uint8List(ow * oh) : null;
    final cr = hasChroma ? Uint8List(ow * oh) : null;
    final p0 = image.planes.first;
    final y0 = p0.bytes, row0 = p0.bytesPerRow;
    final a = step ~/ 4, b = (3 * step) ~/ 4;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final sx = x * step, sy = y * step;
        final (tx, ty) = switch (turns) {
          1 => (h - 1 - y, x),
          2 => (w - 1 - x, h - 1 - y),
          3 => (y, w - 1 - x),
          _ => (x, y),
        };
        final o = ty * ow + tx;
        if (bgra) {
          var sb = 0, sg = 0, sr = 0;
          for (final (dx, dy) in [(a, a), (b, a), (a, b), (b, b)]) {
            final i = (sy + dy) * row0 + (sx + dx) * 4;
            sb += y0[i];
            sg += y0[i + 1];
            sr += y0[i + 2];
          }
          final r = sr / 4, g = sg / 4, bl = sb / 4;
          final yv = 0.299 * r + 0.587 * g + 0.114 * bl;
          luma[o] = yv.round().clamp(0, 255);
          cb![o] = (128 + 0.564 * (bl - yv)).round().clamp(0, 255);
          cr![o] = (128 + 0.713 * (r - yv)).round().clamp(0, 255);
        } else {
          luma[o] =
              (y0[(sy + a) * row0 + sx + a] +
                  y0[(sy + a) * row0 + sx + b] +
                  y0[(sy + b) * row0 + sx + a] +
                  y0[(sy + b) * row0 + sx + b]) >>
              2;
          if (hasChroma) {
            final u = image.planes[1], v = image.planes[2];
            final cx = (sx + step ~/ 2) >> 1, cy = (sy + step ~/ 2) >> 1;
            cb![o] = u.bytes[cy * u.bytesPerRow + cx * (u.bytesPerPixel ?? 1)];
            cr![o] = v.bytes[cy * v.bytesPerRow + cx * (v.bytesPerPixel ?? 1)];
          }
        }
      }
    }
    return GrayFrame(luma, ow, oh, cb: cb, cr: cr);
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
    final file = await controller.takePicture();
    // First: whatever fails after it, the photo is not left behind.
    final photo = await takeFile(File(file.path));
    try {
      await controller.pausePreview();
    } on CameraException {
      // Rest is a saving, not a must.
    }
    return photo;
  }

  @override
  Future<void> resume() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      if (controller.value.isPreviewPaused) await controller.resumePreview();
    } on CameraException {
      // The stream below still brings the page back.
    }
    await _startStream();
  }

  @override
  Future<bool> setTorch(bool on) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return false;
    try {
      await controller.setFlashMode(on ? FlashMode.torch : FlashMode.off);
      return true;
    } on CameraException {
      return false;
    }
  }

  @override
  Future<List<double>> zoomSteps() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return const [];
    try {
      final min = await controller.getMinZoomLevel();
      final max = await controller.getMaxZoomLevel();
      return [
        for (final level in const [1.0, 2.0, 3.0, 5.0])
          if (level >= min && level <= max) level,
      ];
    } on CameraException {
      return const [];
    }
  }

  @override
  Future<void> setZoom(double level) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.setZoomLevel(level);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _frames.close();
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    if (_streaming) await controller.stopImageStream();
    await controller.dispose();
  }
}

/// Photos that could not be deleted; each next photo tries again.
final _leftPhotos = <File>{};

/// The bytes of [file], which is gone after, also when it can't be read: a
/// photo of a page does not stay behind in the cache of the app.
Future<Uint8List> takeFile(File file) async {
  try {
    return await file.readAsBytes();
  } finally {
    _leftPhotos.add(file);
    for (final left in [..._leftPhotos]) {
      try {
        if (await left.exists()) await left.delete();
        _leftPhotos.remove(left);
      } on FileSystemException catch (error, stack) {
        unawaited(AppLog.instance?.record('delete a photo', error, stack));
      }
    }
  }
}
