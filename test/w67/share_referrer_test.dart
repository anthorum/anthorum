import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/mobile_share_intake.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

const _note =
    '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: "audio-1",\n  title: "Audio 1",\n  kind: "audio",\n)\n\n= Audio 1\n';

void main() {
  test('referrer packages map to readable app names', () {
    expect(shareSourceApp('org.telegram.messenger'), 'Telegram');
    expect(shareSourceApp('com.whatsapp'), 'WhatsApp');
    expect(shareSourceApp('com.whatsapp.w4b'), 'WhatsApp');
    expect(shareSourceApp('org.example.chat'), 'org.example.chat');
  });

  test('no referrer and our own packages give no hint', () {
    expect(shareSourceApp(null), isNull);
    expect(shareSourceApp(''), isNull);
    expect(shareSourceApp('org.anthorum.app'), isNull);
    expect(shareSourceApp('org.anthorum.app.profiletest'), isNull);
  });

  test('the property is written once and the note still compiles', () async {
    final out = addSourceApp(_note, 'Telegram');
    expect(scanNote('notes/a.typ', out).properties['source_app'], 'Telegram');
    expect(addSourceApp(out, 'WhatsApp').split('source_app').length, 2);
    final dir = await Directory.systemTemp.createTemp('w67-referrer');
    addTearDown(() => deleteTempDir(dir));
    await Directory('${dir.path}/_system').create();
    await File('typst/tylog/lib.typ').copy('${dir.path}/_system/tylog.typ');
    await File('${dir.path}/a.typ').writeAsString(out);
    final result = await Process.run('typst', [
      'compile',
      '--root',
      dir.path,
      '${dir.path}/a.typ',
      '${dir.path}/a.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });
}
