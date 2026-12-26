import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/ai/api_keys.dart';
import '../support/temp_dir.dart';

void main() {
  test('worker key file mirrors saved keys for the Mac scripts', () async {
    final home = await Directory.systemTemp.createTemp('keys-home-');
    addTearDown(() => deleteTempDir(home));
    final file = File('${home.path}/keys.json');
    await mirrorWorkerKey('studio', 'sk-1', supportDir: home.path);
    await mirrorWorkerKey('other', 'sk-2', supportDir: home.path);
    expect(jsonDecode(file.readAsStringSync()), {
      'studio': 'sk-1',
      'other': 'sk-2',
    });
    expect(file.statSync().modeString(), 'rw-------');
    await mirrorWorkerKey('studio', null, supportDir: home.path);
    expect(jsonDecode(file.readAsStringSync()), {'other': 'sk-2'});
  }, skip: Platform.isWindows ? 'POSIX file modes' : false);
}
