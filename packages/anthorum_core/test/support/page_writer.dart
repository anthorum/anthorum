// A program of its own for page_write_parallel_test.dart: replaces the page and
// waits before the write until the other one compared too, or for a second.
import 'dart:io';

import 'package:anthorum_core/src/agent_edits.dart';
import 'package:anthorum_core/src/storage.dart';

class _Slow extends LocalVaultStorage {
  _Slow(super.root, this.dir, this.name);

  final String dir, name;

  @override
  Future<void> writeText(String path, String text) async {
    File('$dir/compared-$name').writeAsStringSync('');
    final other = File('$dir/compared-${name == 'a' ? 'b' : 'a'}');
    for (var i = 0; i < 100 && !other.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await super.writeText(path, text);
  }
}

Future<void> main(List<String> args) async {
  final [dir, name] = args;
  await replaceNoteIfUnchanged(
    _Slow(Directory('$dir/vault'), dir, name),
    'notes/page.typ',
    'Before.\n',
    'After $name.\n',
  );
}
