import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final settings = File('lib/app_mobile/settings_flow.dart').readAsStringSync();
  final sync = File('lib/app_mobile/sync_flow.dart').readAsStringSync();

  test('_syncNow takes a prompt flag and only prompts when it is set', () {
    expect(
      RegExp(
        r'Future<void> _syncNow\(\{[^}]*bool prompt = true',
      ).hasMatch(sync),
      isTrue,
    );
    expect(
      RegExp(
        r'on WorkspaceSyncNotConfigured\s*\{\s*if \(prompt\)',
      ).hasMatch(sync),
      isTrue,
    );
  });

  test('every settings save syncs without prompting (W67.G-8)', () {
    final calls = RegExp(r'_syncNow\(([^)]*)\)').allMatches(settings).toList();
    expect(calls.length, 5);
    for (final call in calls) {
      expect(call.group(1), contains('prompt: false'));
    }
  });
}
