import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/mobile_share_intake.dart';

void main() {
  test('a Telegram voice message is audio by MIME or .oga, with a hint', () {
    // Telegram names the file by its numeric stem, no extension (W67.F-18).
    expect(
      isSharedAudio('/c/shared/u/2_5798459682167201959', 'audio/ogg'),
      isTrue,
    );
    expect(
      isSharedAudio('/c/shared/u/2_5798.oga', 'application/octet-stream'),
      isTrue,
    );
    expect(isSharedAudio('/c/shared/u/a.pdf', 'application/pdf'), isFalse);
    expect(shareSourceApp('org.telegram.messenger.beta'), 'Telegram');
    // Huawei chooser: no referrer, the file provider authority is used.
    expect(shareSourceApp('org.telegram.messenger.beta.provider'), 'Telegram');
    expect(
      shareSourceApp('com.example.notes.fileprovider'),
      'com.example.notes',
    );
    expect(shareSourceApp('media'), isNull);
    expect(shareSourceApp('com.android.providers.downloads.documents'), isNull);
  });
}
