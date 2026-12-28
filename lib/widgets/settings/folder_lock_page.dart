// Surface: settingsSync
import 'dart:io';
import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart'
    show
        AgeNoMatch,
        AppPaths,
        restoreEncryptedBackup,
        writeEncryptedBackup,
        writeHomePointer;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/folder_secrets.dart';
import '../anthorum_password_dialog.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'settings_page.dart';

// Frame: settings_folder_lock
/// Settings › Sync › Lock and backup (docs/app-folders.md →
/// Passwords): the Anthorum password that locks saved passwords inside the
/// Anthorum folder (level 1), and one encrypted file of the whole folder
/// (level 2). Computers only.
class FolderLockPage extends StatefulWidget {
  const FolderLockPage({super.key});

  @override
  State<FolderLockPage> createState() => _FolderLockPageState();
}

class _FolderLockPageState extends State<FolderLockPage> {
  var _busy = false;

  Future<String?> _ask(AnthorumPasswordDialog dialog) =>
      // No frame: shows AnthorumPasswordDialog, which is under "framed"
      showDialog<String>(context: context, builder: (_) => dialog);

  /// The result of [work], with the page busy meanwhile; null once its error
  /// was told.
  Future<T?> _busyWhile<T>(String doing, Future<T> Function() work) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      return await work();
    } on StateError catch (error) {
      // Its reason is written for the reader (a password can't be kept here).
      if (mounted) showSnack(context, error.message);
      return null;
    } catch (error, stack) {
      showError(messenger, doing, error, stack: stack);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(String doing, Future<String> Function() work) async {
    final message = await _busyWhile(doing, work);
    if (message != null && mounted) showSnack(context, message);
  }

  Future<void> _setPassword() async {
    final password = await _ask(setAnthorumPasswordDialog());
    if (password == null) return;
    await _run('set the password', () async {
      return await FolderSecrets.turnOn(password)
          ? 'Saved passwords are locked in the Anthorum folder'
          : 'The Anthorum password is on. This device\'s password store did '
                'not answer: passwords only it holds are not in the folder yet';
    });
  }

  Future<void> _changePassword() async {
    var wrong = false;
    while (mounted) {
      final both = await _ask(
        AnthorumPasswordDialog(
          title: 'Change Anthorum password',
          message: 'Saved passwords stay; only the password changes.',
          action: 'Change',
          repeat: true,
          current: true,
          wrong: wrong,
        ),
      );
      if (both == null) return;
      final [current, next] = both.split('\u0000');
      final changed = await _busyWhile(
        'change the password',
        () => FolderSecrets.changePassword(current, next),
      );
      if (changed == null || !mounted) return;
      if (changed) {
        showSnack(context, 'Anthorum password changed');
        return;
      }
      wrong = true;
    }
  }

  Future<void> _removePassword() async {
    var wrong = false;
    while (mounted) {
      final password = await _ask(removeAnthorumPasswordDialog(wrong: wrong));
      if (password == null) return;
      final removed = await _busyWhile(
        'remove the password',
        () => FolderSecrets.turnOff(password),
      );
      if (removed == null || !mounted) return;
      if (removed) {
        showSnack(context, 'Anthorum password removed');
        return;
      }
      wrong = true;
    }
  }

  Future<void> _backup() async {
    final password = await _ask(
      const AnthorumPasswordDialog(
        title: 'Encrypted backup',
        message:
            'One locked file of the whole Anthorum folder. Without this '
            'password nobody can open it, you neither.',
        action: 'Next',
        repeat: true,
      ),
    );
    if (password == null) return;
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose where the backup goes',
    );
    if (dir == null) return;
    final folder = AppPaths.current().anthorum;
    final day = DateTime.now().toIso8601String().substring(0, 10);
    var path = '$dir${Platform.pathSeparator}Anthorum-backup-$day.age';
    for (var n = 2; File(path).existsSync(); n++) {
      path = '$dir${Platform.pathSeparator}Anthorum-backup-$day-$n.age';
    }
    final output = path;
    await _run('make the backup', () async {
      final count = await _backupApart(folder, output, password);
      return 'Backup saved: $count files in $output';
    });
  }

  Future<void> _restore() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Choose an encrypted backup',
    );
    final backup = picked.isEmpty ? null : picked.single.path;
    if (backup == null) return;
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose where to unpack it',
    );
    if (dir == null) return;
    var target = '$dir${Platform.pathSeparator}Anthorum restored';
    for (var n = 2; Directory(target).existsSync(); n++) {
      target = '$dir${Platform.pathSeparator}Anthorum restored $n';
    }
    final into = target;
    var wrong = false;
    while (mounted) {
      final password = await _ask(
        AnthorumPasswordDialog(
          title: 'Restore backup',
          message: 'Type the password the backup was made with.',
          action: 'Restore',
          wrong: wrong,
        ),
      );
      if (password == null) return;
      setState(() => _busy = true);
      try {
        final count = await _restoreApart(backup, into, password);
        if (!mounted) return;
        setState(() => _busy = false);
        // Such a copy reads its folder from there, and the choice would change
        // the folder of the installed app.
        if (Platform.environment['ANTHORUM_HOME']?.trim().isNotEmpty ?? false) {
          showSnack(context, 'Restored $count files to $into');
          return;
        }
        final use = await showConfirmDialog(
          context,
          title: 'Use the restored folder?',
          message:
              'Restored $count files to $into. Anthorum can use it as its '
              'folder (settings, saved passwords, vault) from the next start.',
          confirmLabel: 'Use it',
        );
        if (use) {
          writeHomePointer(into);
          if (mounted) showSnack(context, 'Restart Anthorum to use it');
        }
        return;
      } on AgeNoMatch {
        wrong = true;
      } catch (error, stack) {
        if (mounted) {
          showError(
            ScaffoldMessenger.of(context),
            'restore the backup',
            error,
            stack: stack,
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = FolderSecrets.isOn;
    return SettingsPage(
      title: 'Lock and backup',
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (!on)
          AppTile(
            icon: Icons.lock_outline,
            title: 'Anthorum password',
            subtitle: 'Off · saved passwords stay on this device',
            onTap: _busy ? null : _setPassword,
          )
        else ...[
          AppTile(
            icon: Icons.lock_outline,
            title: 'Anthorum password',
            subtitle: 'On · saved passwords travel with the folder',
            onTap: _busy ? null : _changePassword,
          ),
          AppTile(
            icon: Icons.lock_open_outlined,
            title: 'Remove Anthorum password',
            subtitle: 'Keep saved passwords on this device only',
            onTap: _busy ? null : _removePassword,
          ),
        ],
        AppTile(
          icon: Icons.backup_outlined,
          title: 'Make encrypted backup',
          subtitle: 'One locked file of the whole Anthorum folder',
          onTap: _busy ? null : _backup,
        ),
        AppTile(
          icon: Icons.settings_backup_restore,
          title: 'Restore encrypted backup',
          subtitle: 'Unpack a backup into a new folder',
          onTap: _busy ? null : _restore,
        ),
      ],
    );
  }
}

// Top level, so that the isolate gets only the three texts: a closure made
// inside the page took the page along, and no backup could be restored.

Future<int> _backupApart(String folder, String output, String password) =>
    Isolate.run(() => writeEncryptedBackup(folder, output, password));

Future<int> _restoreApart(String backup, String target, String password) =>
    Isolate.run(() => restoreEncryptedBackup(backup, target, password));
