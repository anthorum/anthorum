import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/widgets/picture_viewer.dart';

void main() {
  const viewport = Size(400, 400);
  const image = Size(1000, 2000); // drawn 200 x 400, 100 px each side

  Offset map(Matrix4 m, Offset p) => MatrixUtils.transformPoint(m, p);

  test('fits: page, width, height, 100%, text, center', () {
    expect(
      pictureFitMatrix(PictureFit.page, viewport: viewport, image: image),
      Matrix4.identity(),
    );
    final width = pictureFitMatrix(
      PictureFit.width,
      viewport: viewport,
      image: image,
    );
    expect(width.getMaxScaleOnAxis(), 2);
    expect(map(width, const Offset(100, 0)), Offset.zero, reason: 'left edge');
    expect(map(width, const Offset(300, 0)).dx, 400, reason: 'right edge');

    final height = pictureFitMatrix(
      PictureFit.height,
      viewport: viewport,
      image: image,
    );
    expect(height.getMaxScaleOnAxis(), 1, reason: 'already fits by height');

    final actual = pictureFitMatrix(
      PictureFit.actual,
      viewport: viewport,
      image: image,
    );
    expect(actual.getMaxScaleOnAxis(), 5, reason: '1 image px = 1 px');
    expect(map(actual, const Offset(200, 200)), const Offset(200, 200));

    // Writing in the top half: 0.25..0.75 across, 0.1..0.4 down.
    final text = pictureFitMatrix(
      PictureFit.text,
      viewport: viewport,
      image: image,
      text: const Rect.fromLTRB(0.25, 0.1, 0.75, 0.4),
    );
    // 100 x 120 drawn px: the height decides.
    expect(text.getMaxScaleOnAxis(), closeTo(400 / 120, 1e-9));
    expect(map(text, const Offset(150, 40)).dy, closeTo(0, 1e-6));
    expect(map(text, const Offset(200, 100)).dx, closeTo(200, 1e-6));

    final center = pictureFitMatrix(
      PictureFit.center,
      viewport: viewport,
      image: image,
      current: Matrix4.identity()..scaleByDouble(3, 3, 1, 1),
    );
    expect(map(center, const Offset(200, 200)), const Offset(200, 200));
  });

  test('a pinned view carries over, an unpinned one starts fresh', () {
    final moved = const PictureView().rotated().moved(
      Matrix4.identity()..scaleByDouble(2, 2, 1, 1),
    );
    expect(moved.next().turns, 0);
    final pinned = moved.withPinned(true).next();
    expect(pinned.turns, 1);
    expect(pinned.fit, isNull);
    expect(pinned.matrix!.getMaxScaleOnAxis(), 2);
  });

  testWidgets('the Fit menu zooms; the navigator shows while zoomed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final view = ValueNotifier(const PictureView());
    addTearDown(view.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PictureViewer(
            view: view,
            imageSize: image,
            textBox: const Rect.fromLTRB(0.25, 0.1, 0.75, 0.4),
            picture: () => const ColoredBox(color: Colors.white),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('picture-navigator')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('picture-fit')));
    await tester.pumpAndSettle();
    expect(find.text('Crop to text'), findsOneWidget);
    await tester.tap(find.text('Fit width'));
    await tester.pumpAndSettle();
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 2);
    expect(find.byKey(const ValueKey('picture-navigator')), findsOneWidget);

    await tester.tap(find.byTooltip('Pin the view for the next scans'));
    await tester.pump();
    expect(view.value.pinned, isTrue);
    await tester.tap(find.byTooltip('Rotate'));
    await tester.pumpAndSettle();
    expect(view.value.turns, 1);
    expect(find.byType(RotatedBox), findsWidgets);
  });

  testWidgets(
    'desktops show the keys in the menu, phones do not',
    (tester) async {
      final view = ValueNotifier(const PictureView());
      addTearDown(view.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PictureViewer(
              view: view,
              imageSize: image,
              picture: () => const ColoredBox(color: Colors.white),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('picture-fit')));
      await tester.pumpAndSettle();
      final desktop = defaultTargetPlatform == TargetPlatform.windows;
      expect(
        find.text(desktop ? 'Fit width (Alt+W)' : 'Fit width'),
        findsOneWidget,
      );
      expect(find.byTooltip(desktop ? 'Rotate (Alt+R)' : 'Rotate'), findsOne);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );
}
