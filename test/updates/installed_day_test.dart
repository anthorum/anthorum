import 'dart:io';

import 'package:anthorum/app_version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the day a version first ran is kept until the next one', () async {
    final support = await Directory.systemTemp.createTemp('installed-');
    addTearDown(() => support.delete(recursive: true));
    final first = DateTime(2026, 12, 1), later = DateTime(2026, 12, 9);

    expect(await installedDay(support, '1.0.0+1', now: first), first);
    expect(await installedDay(support, '1.0.0+1', now: later), first);
    expect(await installedDay(support, '1.0.1+2', now: later), later);
  });
}
