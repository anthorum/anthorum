import 'package:anthorum/extensions.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum/play_build.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show optionalBuiltInExtensions;
import 'package:flutter_test/flutter_test.dart';

/// CI runs this file twice: in the full app, and after `tool/leave_out.py
/// --all`. It names no extension's code, so it also shows that the whole app
/// (`main.dart`) compiles without them.
void main() {
  final here = {for (final e in appExtensions) e.id};

  test('the app is there', () => expect(const AnthorumApp(), isNotNull));

  test('an extension that is not in this build is not offered', () {
    expect(packagedExtensions, containsAll(here));
    expect(optionalBuiltInExtensions.keys, containsAll(packagedExtensions));
    for (final id in packagedExtensions) {
      expect(extensionOffered(id), here.contains(id), reason: id);
    }
    // A synced vault can have them on: that choice does nothing here.
    expect(extensionsOn({for (final id in packagedExtensions) id: true}), here);
  });

  test('every way in belongs to the extension that has it', () {
    for (final extension in appExtensions) {
      for (final entry in extension.more) {
        expect(entry.surface.owner, extension.id);
      }
    }
  });
}
