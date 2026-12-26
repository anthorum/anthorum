import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';

void main() {
  const thesis = HealthFinding(
    'projects/thesis/ch1.typ',
    'missing-note-header',
  );
  const thesis2 = HealthFinding(
    'projects/thesis/ch2.typ',
    'missing-note-header',
  );
  const other = HealthFinding('notes/a.typ', 'missing-note-header');
  const project = HealthFinding('projects/trip/a.typ', 'unreadable');

  test('thesis findings go to the protected group, order kept', () {
    final split = splitProtected([thesis, other, thesis2, project]);
    expect(split.protected.map((f) => f.path), [
      'projects/thesis/ch1.typ',
      'projects/thesis/ch2.typ',
    ]);
    expect(split.open.map((f) => f.path), [
      'notes/a.typ',
      'projects/trip/a.typ',
    ]);
  });

  test('no thesis finding leaves the protected group empty', () {
    final split = splitProtected([other]);
    expect(split.protected, isEmpty);
    expect(split.open, hasLength(1));
  });

  test('the reason names the folder and Hermes', () {
    expect(
      kProtectedHealthReason,
      'This folder is protected. Change the page in the app that owns it.',
    );
  });
}
