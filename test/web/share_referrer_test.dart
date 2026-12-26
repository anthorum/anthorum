import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/mobile_share_intake.dart';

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
}
