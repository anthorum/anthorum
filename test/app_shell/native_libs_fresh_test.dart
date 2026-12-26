import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A local release build links the prebuilt Typst libraries verbatim. When
/// they predate the Rust bridge, every Typst call fails at startup with
/// "Content hash on Dart side ... is different from Rust side" (shipped to
/// the A24 and the Mac on 2026-11-28). Rebuild: `tool/setup_typst_native.sh`.
void main() {
  test(
    'prebuilt Android and macOS Typst libraries are newer than the bridge',
    () {
      // On CI file times mean nothing (fresh checkout, cached libraries); the release jobs run tool/assert_source_built.sh.
      if (Platform.environment['CI'] == 'true') return;
      const package = 'packages/typst_flutter';
      final prebuilt = Directory('$package/.typst_flutter_prebuilt');
      if (!prebuilt.existsSync()) return; // No native build on this machine.
      final sources = [
        File('$package/lib/src/rust/frb_generated.dart'),
        // The importer crate is linked into the same library.
        for (final dir in [
          '$package/rust/src',
          'packages/anthorum_import_core/src',
        ])
          ...Directory(dir).listSync(recursive: true).whereType<File>(),
      ];
      final newest = sources
          .map((file) => file.lastModifiedSync())
          .reduce((a, b) => a.isAfter(b) ? a : b);
      final libs = [
        for (final platform in ['android', 'macos'])
          if (Directory('${prebuilt.path}/$platform').existsSync())
            ...Directory('${prebuilt.path}/$platform')
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.so') || f.path.endsWith('.a')),
      ];
      for (final lib in libs) {
        expect(
          lib.lastModifiedSync().isAfter(newest),
          isTrue,
          reason:
              '${lib.path} predates the Rust bridge; run '
              'tool/setup_typst_native.sh before building',
        );
      }
    },
  );
}
