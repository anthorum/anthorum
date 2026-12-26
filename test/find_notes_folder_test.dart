import 'dart:io';

import 'package:anthorum_ui/anthorum_home.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

/// "In a folder on this device" on the start page.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('finds a vault, the first vault in a folder, or a whole copy', () async {
    final root = await Directory.systemTemp.createTemp('find-notes');
    addTearDown(() => root.delete(recursive: true));
    final sep = Platform.pathSeparator;
    final vault = Directory('${root.path}${sep}Vault');
    await vault.create();
    // Nothing of Anthorum yet: neither the folder nor the empty one in it.
    expect(await findNotesFolder(root.path), (home: null, notes: null));
    await Vault(vault).ensureCreated();
    expect(await findNotesFolder(vault.path), (home: null, notes: vault.path));
    expect(await findNotesFolder(root.path), (home: null, notes: vault.path));
    await Directory('${root.path}${sep}System').create();
    expect(await findNotesFolder(root.path), (home: root.path, notes: null));
  });
}
