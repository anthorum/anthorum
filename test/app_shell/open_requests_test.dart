import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/open_requests.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('open requests keep each path once and skip flags', () async {
    final requests = OpenRequests.instance;
    requests.take();
    var fired = 0;
    final sub = requests.changes.listen((_) => fired++);
    addTearDown(sub.cancel);
    requests.add([
      '/a/Family.anthorumshare',
      '--flag',
      '',
      '/a/Family.anthorumshare',
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(fired, 1);
    expect(requests.take(), ['/a/Family.anthorumshare']);
    expect(requests.take(), isEmpty);
  });

  test('startup accepts group bundles', () async {
    final requests = OpenRequests.instance;
    requests.take();
    await requests.start(['/tmp/group.ANTHORUMSYNC', '--flag']);
    expect(requests.take(), ['/tmp/group.ANTHORUMSYNC']);
  });

  test('the Windows inbox sits under LOCALAPPDATA', () {
    expect(
      windowsOpenInbox({'LOCALAPPDATA': r'C:\Users\a\AppData\Local'}),
      r'C:\Users\a\AppData\Local\Anthorum\open-inbox',
    );
    expect(windowsOpenInbox({}), isNull);
  });

  test('the registry file opens .anthorumshare with the launcher', () {
    final reg = windowsShareTypeRegistry(r'C:\Tools\Anthorum-windows.exe');
    expect(reg, startsWith('Windows Registry Editor Version 5.00\r\n'));
    for (final type in ['anthorumshare', 'tylogshare']) {
      expect(
        reg,
        contains('[HKEY_CURRENT_USER\\Software\\Classes\\.$type]'),
      );
    }
    expect(reg, contains('@="Anthorum"'));
    expect(reg, contains(r'@="\"C:\\Tools\\Anthorum-windows.exe\" \"%1\""'));
  });
}
