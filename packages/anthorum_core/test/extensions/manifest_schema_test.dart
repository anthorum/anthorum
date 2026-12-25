import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/src/extension_settings.dart';
import 'package:test/test.dart';

void main() {
  test('the pack schema lists every built-in extension', () {
    final schema = File(
      '../../docs/modules/manifest.schema.json',
    ).readAsStringSync();
    final lists = <Set<Object?>>[];
    void walk(Object? value) {
      if (value is Map) {
        final names = value['enum'];
        if (names is List && names.contains('scan')) lists.add(names.toSet());
        value.values.forEach(walk);
      } else if (value is List) {
        value.forEach(walk);
      }
    }

    walk(jsonDecode(schema));
    expect(lists, [optionalBuiltInExtensions.keys.toSet()]);
  });
}
