import 'package:test/test.dart';
import 'package:tylog_scan/tylog_scan.dart';

Quad page([double dx = 0]) => Quad(
  Pt(0.15 + dx, 0.2),
  Pt(0.85 + dx, 0.2),
  Pt(0.85 + dx, 0.8),
  Pt(0.15 + dx, 0.8),
);

void main() {
  test('takes the page once it holds still', () {
    final live = AutoCapture();
    final takes = [for (var i = 0; i < 4; i++) live.add(page())];
    expect(takes, [false, false, false, true]);
  });

  test('a page just taken is not taken again', () {
    final live = AutoCapture();
    for (var i = 0; i < 4; i++) {
      live.add(page());
    }
    live.taken();
    for (var i = 0; i < 20; i++) {
      expect(live.add(page(0.002 * (i % 2))), isFalse);
    }
  });

  test('re-arms when the page leaves the view', () {
    final live = AutoCapture();
    for (var i = 0; i < 4; i++) {
      live.add(page());
    }
    live.taken();
    for (var i = 0; i <= AutoCapture.keepMissed; i++) {
      live.add(null);
    }
    expect(live.armed, isTrue);
    final takes = [for (var i = 0; i < 4; i++) live.add(page())];
    expect(takes.last, isTrue);
  });

  test('re-arms when a new page lies elsewhere', () {
    final live = AutoCapture();
    for (var i = 0; i < 4; i++) {
      live.add(page());
    }
    live.taken();
    final takes = [for (var i = 0; i < 4; i++) live.add(page(0.1))];
    expect(takes.last, isTrue);
  });

  test('one missed frame keeps the outline; small moves are smoothed', () {
    final live = AutoCapture();
    live.add(page());
    live.add(null);
    expect(live.shown, isNotNull);
    live.add(page(0.02));
    expect(live.shown!.tl.x, closeTo(0.16, 1e-9));
  });
}
