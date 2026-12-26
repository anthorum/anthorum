import 'dart:io';

import 'package:anthorum_core/storage.dart';

/// Writes the file in the first argument over and over, each time full of one
/// letter, until the test kills it.
Future<void> main(List<String> arguments) async {
  final file = File(arguments.single);
  for (var i = 0; ; i++) {
    final bytes = List.filled(2 << 20, 65 + i % 26);
    if (i.isEven) {
      await writeFileAtomic(file, bytes);
    } else {
      writeFileAtomicSync(file, bytes);
    }
    if (i == 1) stdout.writeln('writing');
  }
}
