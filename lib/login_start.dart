import 'dart:convert';
import 'dart:io';
import 'package:anthorum_ui/desktop.dart';

import 'package:anthorum_core/storage.dart' show writeFileAtomic;

/// Start Anthorum when the user logs in, hidden in the tray / menu bar, so
/// sync, the vault watcher and AI processing run without opening a window.
///
/// Each desktop keeps the setting in its own OS place, so there is nothing
/// to store in the vault and the OS settings show the same state:
/// - macOS: `~/Library/LaunchAgents/org.anthorum.app.login.plist`, which runs
///   `open -a Anthorum.app --args --hidden` at login;
/// - Windows: the `Anthorum` value under
///   `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`;
/// - Linux: `~/.config/autostart/org.anthorum.app.desktop` (XDG autostart,
///   honoured by Xfce, GNOME, KDE).
///
/// `--hidden` is read by the native runners (macos/Runner/AppDelegate.swift,
/// windows/runner/main.cpp, linux/runner/my_application.cc): the window stays
/// hidden while a tray shows the icon.
class LoginStart {
  LoginStart({Map<String, String>? environment, String? executable})
    : _environment = environment ?? Platform.environment,
      _executable = executable ?? Platform.resolvedExecutable;

  final Map<String, String> _environment;
  final String _executable;

  /// A test without its own environment must not touch the computer it runs on:
  /// one that pressed the switch rewrote the real login entry of a Mac.
  bool get _inTest =>
      identical(_environment, Platform.environment) &&
      _environment.containsKey('FLUTTER_TEST');

  /// This device's login start, or null where there is none (phones, and a
  /// test copy beside the real app: `ANTHORUM_INSTANCE`, whose login entry
  /// would replace the real app's).
  static LoginStart? forPlatform([Map<String, String>? environment]) =>
      isDesktopPlatform &&
          ((environment ?? Platform.environment)['ANTHORUM_INSTANCE']?.trim() ??
                  '')
              .isEmpty
      ? LoginStart()
      : null;

  String? get _home => _environment['HOME'];

  File? get _macAgent {
    final home = _home;
    if (home == null) return null;
    return File('$home/Library/LaunchAgents/$macLoginAgentLabel.plist');
  }

  File? get _linuxEntry {
    final config = _environment['XDG_CONFIG_HOME'];
    final base = config != null && config.isNotEmpty
        ? config
        : (_home == null ? null : '$_home/.config');
    if (base == null) return null;
    return File('$base/autostart/org.anthorum.app.desktop');
  }

  Future<bool> isEnabled() async {
    if (_inTest) return false;
    try {
      if (Platform.isMacOS) return await _macAgent?.exists() ?? false;
      if (Platform.isLinux) return await _linuxEntry?.exists() ?? false;
      if (Platform.isWindows) {
        return await windowsLoginStartOn();
      }
    } on Object {
      // No access: show it as off.
    }
    return false;
  }

  /// Turns login start on or off; throws when the OS refuses.
  Future<void> setEnabled(bool on) async {
    if (_inTest) return;
    if (Platform.isMacOS) {
      final agent = _macAgent;
      if (agent == null) throw StateError('No home folder');
      if (on) {
        await writeFileAtomic(
          agent,
          utf8.encode(macLoginAgentPlist(macAppBundle(_executable))),
        );
      } else if (await agent.exists()) {
        await agent.delete();
      }
      return;
    }
    if (Platform.isLinux) {
      final entry = _linuxEntry;
      if (entry == null) throw StateError('No home folder');
      if (on) {
        // An AppImage runs from a temporary mount: start the AppImage itself.
        final appImage = _environment['APPIMAGE'];
        await writeFileAtomic(
          entry,
          utf8.encode(
            linuxAutostartEntry(
              appImage != null && appImage.isNotEmpty ? appImage : _executable,
            ),
          ),
        );
      } else if (await entry.exists()) {
        await entry.delete();
      }
      return;
    }
    if (Platform.isWindows) {
      // The single-file Anthorum-windows.exe unpacks the app and passes its own
      // path as ANTHORUM_LAUNCHER: start that, as the Start menu does.
      final launcher = _environment['ANTHORUM_LAUNCHER'];
      final exe = launcher != null && launcher.isNotEmpty
          ? launcher
          : _executable;
      await setWindowsLoginStart(on, exe);
    }
  }
}

typedef RunProgram = Future<ProcessResult> Function(String, List<String>);

Future<bool> windowsLoginStartOn({RunProgram run = Process.run}) async =>
    (await run('reg', [
      'query',
      windowsRunKey,
      '/v',
      windowsRunValueName,
    ])).exitCode ==
    0;

/// Writes or removes the Run value; throws when Windows refuses.
Future<void> setWindowsLoginStart(
  bool on,
  String exe, {
  RunProgram run = Process.run,
}) async {
  final result = await run('reg', [
    on ? 'add' : 'delete',
    windowsRunKey,
    '/v',
    windowsRunValueName,
    if (on) ...['/t', 'REG_SZ', '/d', windowsRunCommand(exe)],
    '/f',
  ]);
  if (result.exitCode == 0) return;
  // Deleting a value that is not there fails too, and is fine.
  // But a question that fails too says that only when the list can be read.
  if (!on &&
      !await windowsLoginStartOn(run: run) &&
      await _windowsRunListKnown(run)) {
    return;
  }
  throw ProcessException('reg', const [], '${result.stderr}');
}

/// The list of programs can be read, or a new Windows user has none yet.
Future<bool> _windowsRunListKnown(RunProgram run) async {
  if ((await run('reg', ['query', windowsRunKey])).exitCode == 0) return true;
  final name = windowsRunKey.substring(windowsRunKey.lastIndexOf(r'\'));
  final parent = await run('reg', [
    'query',
    windowsRunKey.substring(0, windowsRunKey.length - name.length),
  ]);
  return parent.exitCode == 0 &&
      !'${parent.stdout}'
          .split('\n')
          .any(
            (line) => line.trim().toLowerCase().endsWith(name.toLowerCase()),
          );
}

const hiddenStartFlag = '--hidden';
const macLoginAgentLabel = 'org.anthorum.app.login';
const windowsRunKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
const windowsRunValueName = 'Anthorum';

/// `/Applications/Anthorum.app` from `/Applications/Anthorum.app/Contents/MacOS/x`.
String macAppBundle(String executable) {
  final marker = executable.lastIndexOf('.app/');
  return marker < 0 ? executable : executable.substring(0, marker + 4);
}

String _xml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

String macLoginAgentPlist(String appBundle) =>
    '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$macLoginAgentLabel</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>${_xml(appBundle)}</string>
    <string>--args</string>
    <string>$hiddenStartFlag</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
''';

/// Quotes a path for a desktop entry's Exec line.
String _desktopExec(String path) =>
    '"${path.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll(r'$', r'\$').replaceAll('`', r'\`')}"';

String linuxAutostartEntry(String executable) =>
    '''
[Desktop Entry]
Type=Application
Name=Anthorum
Comment=Start Anthorum in the tray at login
Exec=${_desktopExec(executable)} $hiddenStartFlag
Icon=org.anthorum.app
Terminal=false
X-GNOME-Autostart-enabled=true
''';

String windowsRunCommand(String exe) => '"$exe" $hiddenStartFlag';
