import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every font in the app has its licence on the Licences page', () {
    // Flutter reads this file for the page: one part per licence.
    final parts = File(
      'packages/typst_flutter/LICENSE',
    ).readAsStringSync().split('\n${'-' * 80}\n');
    final names = {
      'DejaVuSansMono': 'DejaVu Sans Mono (font)',
      'LibertinusSerif': 'Libertinus Serif (font)',
      'NewCMMath': 'New Computer Modern Math (font)',
    };
    final fonts = Directory('packages/typst_flutter/rust/assets/fonts')
        .listSync()
        .map((file) => file.uri.pathSegments.last)
        .where((name) => name.endsWith('.ttf') || name.endsWith('.otf'));
    for (final font in fonts) {
      final name = names[font.split(RegExp('[-.]')).first];
      expect(name, isNotNull, reason: '$font needs a licence');
      expect(
        parts.where((part) => part.startsWith('$name\n\n')),
        hasLength(1),
        reason: font,
      );
    }
  });
}
