import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/surfaces.dart';
import 'package:anthorum_core/anthorum_core.dart' show optionalBuiltInExtensions;

/// CX.1: the core's first glance stays inside its budget (decision 0057).
void main() {
  test('core entries stay within the budget of each place', () {
    for (final place in SurfacePlace.values) {
      final core = Surface.values
          .where((s) => s.place == place && s.isCore)
          .map((s) => s.label)
          .toList();
      expect(
        core.length,
        lessThanOrEqualTo(coreBudget[place]!),
        reason:
            '$place has ${core.length} core entries $core; move one into an '
            'extension or raise coreBudget with a reason',
      );
    }
  });

  test('every owner is a first-party extension', () {
    for (final surface in Surface.values) {
      final owner = surface.owner;
      if (owner == null) continue;
      expect(
        optionalBuiltInExtensions.keys,
        contains(owner),
        reason: '${surface.name} names an unknown extension',
      );
    }
  });

  test('every extension entry is gated somewhere in the app', () {
    final source = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !file.path.endsWith('surfaces.dart'))
          file.readAsStringSync(),
    ].join('\n');
    for (final surface in Surface.values.where((s) => !s.isCore)) {
      expect(
        source.contains('Surface.${surface.name}'),
        isTrue,
        reason: '${surface.name} (${surface.owner}) is never checked',
      );
    }
  });

  test('a new vault shows the core only', () {
    final shown = Surface.values.where((s) => s.shownWith(const {}));
    expect(shown.every((s) => s.isCore), isTrue);
    expect(
      Surface.values.where((s) => s.shownWith({'research'})),
      contains(Surface.libraryArticles),
    );
  });
}
