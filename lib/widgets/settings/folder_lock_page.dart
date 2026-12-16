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

import '../../folder_secrets.dart';
import '../anthorum_password_dialog.dart';
import '../dialogs.dart';
import '../ds/app_tile.dart';
import '../snack.dart';
import 'settings_page.dart';

/// Settings › Devices and backup › Lock and backup (docs/app-folders.md →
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
      showDialog<String>(context: context, builder: (_) => dialog);

  Future<void> _run(Future<String> Function() work) async {
    setState(() => _busy = true);
    try {
      final message = await work();
      if (mounted) showSnack(context, message);
    } catch (error) {
      if (mounted) showSnack(context, 'Could not finish: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPassword() async {
    final password = await _ask(setAnthorumPasswordDialog());
    if (password == null) return;
    await _run(() async {
      await FolderSecrets.turnOn(password);
      return 'Saved passwords are locked in the Anthorum folder';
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
      if (await FolderSecrets.changePassword(current, next)) {
        if (mounted) showSnack(context, 'Anthorum password changed');
        return;
      }
      wrong = true;
    }
  }

  Future<void> _removePassword() async {
    var wrong = false;
    while (mounted) {
      final password = await _ask(
        AnthorumPasswordDialog(
          title: 'Remove Anthorum password',
          message:
              'Saved passwords then stay on this computer only; a copy of '
              'the folder no longer carries them.',
          action: 'Remove',
          wrong: wrong,
        ),
      );
      if (password == null) return;
      if (await FolderSecrets.turnOff(password)) {
        if (mounted) {
          setState(() {});
          showSnack(context, 'Anthorum password removed');
        }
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
    await _run(() async {
      final count = await Isolate.run(
        () => writeEncryptedBackup(folder, output, password),
      );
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
        final count = await Isolate.run(
          () => restoreEncryptedBackup(backup, into, password),
        );
        if (!mounted) return;
        setState(() => _busy = false);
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
      } catch (error) {
        if (mounted) showSnack(context, 'Could not restore: $error');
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
            subtitle: 'Off · saved passwords stay on this computer',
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
            subtitle: 'Keep saved passwords on this computer only',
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
