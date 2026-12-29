import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/login_start.dart';

void main() {
  test('the Mac login agent opens the app bundle hidden', () {
    final bundle = macAppBundle('/Applications/TyLog.app/Contents/MacOS/TyLog');
    expect(bundle, '/Applications/TyLog.app');
    final plist = macLoginAgentPlist('/Users/a/R&D/TyLog.app');
    expect(plist, contains('<string>/usr/bin/open</string>'));
    expect(plist, contains('<string>/Users/a/R&amp;D/TyLog.app</string>'));
    expect(plist, contains('<string>--hidden</string>'));
    expect(plist, contains('<key>RunAtLoad</key>'));
  });

  test('the Linux autostart entry quotes the executable', () {
    final entry = linuxAutostartEntry(r'/home/a/My Apps/TyLog$1.AppImage');
    expect(
      entry,
      contains(r'Exec="/home/a/My Apps/TyLog\$1.AppImage" --hidden'),
    );
    expect(entry, startsWith('[Desktop Entry]\n'));
  });

  test('the Windows Run value starts the launcher hidden', () {
    expect(
      windowsRunCommand(r'C:\Users\a\Anthorum-windows.exe'),
      r'"C:\Users\a\Anthorum-windows.exe" --hidden',
    );
  });

  test('turning it off on Windows fails aloud when the value stays', () async {
    var there = true, allowed = false, readable = true;
    Future<ProcessResult> reg(String program, List<String> arguments) async {
      if (arguments.first == 'delete' && allowed) there = false;
      final ok = arguments.first == 'query'
          ? readable && (there || !arguments.contains('/v'))
          : allowed && there;
      return ProcessResult(1, ok || allowed ? 0 : 1, '', 'Access is denied.');
    }

    await expectLater(
      setWindowsLoginStart(false, 'a.exe', run: reg),
      throwsA(isA<ProcessException>()),
    );
    // Neither the value nor the list can be read: nobody knows.
    readable = false;
    await expectLater(
      setWindowsLoginStart(false, 'a.exe', run: reg),
      throwsA(isA<ProcessException>()),
    );
    readable = true;
    // Nothing to remove: Windows fails too, and that is fine.
    there = false;
    await setWindowsLoginStart(false, 'a.exe', run: reg);
    there = allowed = true;
    await setWindowsLoginStart(false, 'a.exe', run: reg);
    expect(there, isFalse);
  });

  test('Windows without a list of programs has nothing to remove', () async {
    var folders = r'HKEY_CURRENT_USER\Software\...\CurrentVersion\RunOnce';
    Future<ProcessResult> reg(String program, List<String> arguments) async =>
        arguments.length == 2 && !arguments.last.endsWith('Run')
        ? ProcessResult(1, 0, '$folders\r\n', '')
        : ProcessResult(1, 1, '', 'unable to find the key');
    await setWindowsLoginStart(false, 'a.exe', run: reg);
    // The list is there and can't be read: nobody knows.
    folders = r'HKEY_CURRENT_USER\Software\...\CurrentVersion\Run';
    await expectLater(
      setWindowsLoginStart(false, 'a.exe', run: reg),
      throwsA(isA<ProcessException>()),
    );
  });

  test('Windows keeps and removes the value', () async {
    // A name of its own: the entry of a real app stays as it is.
    Future<ProcessResult> reg(String program, List<String> arguments) =>
        Process.run(program, [
          for (final argument in arguments)
            argument == windowsRunValueName ? 'Anthorum-test' : argument,
        ]);
    addTearDown(() => setWindowsLoginStart(false, 'a.exe', run: reg));
    expect(await windowsLoginStartOn(run: reg), isFalse);
    await setWindowsLoginStart(false, r'C:\a b\a.exe', run: reg);
    await setWindowsLoginStart(true, r'C:\a b\a.exe', run: reg);
    expect(await windowsLoginStartOn(run: reg), isTrue);
    await setWindowsLoginStart(false, r'C:\a b\a.exe', run: reg);
    expect(await windowsLoginStartOn(run: reg), isFalse);
  }, skip: Platform.isWindows ? null : 'needs the registry of Windows');

  test(
    'Linux login start writes and removes the XDG autostart entry',
    () async {
      final config = await Directory.systemTemp.createTemp('login_start');
      addTearDown(() => config.delete(recursive: true));
      final start = LoginStart(
        environment: {'XDG_CONFIG_HOME': config.path, 'HOME': config.path},
        executable: '/opt/tylog/tylog',
      );
      expect(await start.isEnabled(), isFalse);
      await start.setEnabled(true);
      final entry = File('${config.path}/autostart/org.anthorum.app.desktop');
      expect(
        await entry.readAsString(),
        contains('"/opt/tylog/tylog" --hidden'),
      );
      expect(await start.isEnabled(), isTrue);
      await start.setEnabled(false);
      expect(await entry.exists(), isFalse);
    },
    skip: !Platform.isLinux,
  );
}
