import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Incoming audio cards have wording for alias and tags (W67.F-14)', () {
    final source = File('lib/app_mobile/incoming_sheet.dart').readAsStringSync();
    expect(source, contains("proposal.kind == 'alias'"));
    expect(source, contains("'Set title'"));
    expect(source, contains("proposal.kind == 'tags'"));
    expect(source, contains("'Add tags'"));
    // the old wording stays for tasks and agenda items
    expect(source, contains("'Add task'"));
    expect(source, contains("'Add to agenda'"));
  });
}
