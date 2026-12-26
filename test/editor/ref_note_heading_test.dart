import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';

void main() {
  test('refNoteHeading extracts and unescapes the optional heading', () {
    expect(
      refNoteHeading(
        r'#tylog.ref-note("target", heading: "Deep \"dive\"")[link]',
      ),
      'Deep "dive"',
    );
    expect(refNoteHeading(r'#tylog.ref-note("target")[link]'), isNull);
  });

  test('refNoteLabel extracts the passage label, not the heading', () {
    expect(
      refNoteLabel(
        r'#tylog.ref-note("paper", heading: "H", label: "paper-p4-a3f")[x]',
      ),
      'paper-p4-a3f',
    );
    expect(
      refNoteLabel(r'#tylog.ref-note("t", heading: "label: no")[x]'),
      isNull,
    );
  });
}
