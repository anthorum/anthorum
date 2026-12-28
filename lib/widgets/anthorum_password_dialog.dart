import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';

// Frame: anthorum_password_set, anthorum_password_unlock
/// Asks for a password of the Anthorum folder (docs/app-folders.md →
/// Passwords): the Anthorum password that locks saved passwords, or the
/// password of an encrypted backup. With [repeat] it is a new password,
/// typed twice; [current] adds the old one first. Returns the new (or only)
/// password, or with [current] `'old\u0000new'`.
class AnthorumPasswordDialog extends StatefulWidget {
  const AnthorumPasswordDialog({
    super.key,
    required this.title,
    required this.message,
    required this.action,
    this.repeat = false,
    this.current = false,
    this.wrong = false,
  });

  final String title;
  final String message;
  final String action;

  /// A new password: typed twice.
  final bool repeat;

  /// Also asks for the current password (changing it).
  final bool current;

  /// The last try was the wrong password.
  final bool wrong;

  @override
  State<AnthorumPasswordDialog> createState() => _AnthorumPasswordDialogState();
}

class _AnthorumPasswordDialogState extends State<AnthorumPasswordDialog> {
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _again = TextEditingController();
  String? _mismatch, _noPassword, _noCurrent;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  void _done() {
    final password = _password.text;
    const empty = 'Enter a password';
    setState(() {
      _noCurrent = widget.current && _current.text.isEmpty ? empty : null;
      _noPassword = password.isEmpty ? empty : null;
      _mismatch = widget.repeat && password != _again.text
          ? 'The two passwords differ'
          : null;
    });
    if ((_noCurrent ?? _noPassword ?? _mismatch) != null) return;
    Navigator.pop(
      context,
      widget.current ? '${_current.text}\u0000$password' : password,
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? error,
    bool focus = false,
  }) => TextField(
    controller: controller,
    autofocus: focus,
    obscureText: true,
    decoration: InputDecoration(
      labelText: label,
      border: kFieldBorder,
      errorText: error,
    ),
    onSubmitted: (_) => _done(),
  );

  @override
  Widget build(BuildContext context) {
    final wrong = widget.wrong ? 'Wrong password' : null;
    return AlertDialog(
      // Large text and an open keyboard leave less room than the fields need.
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.message),
          const SizedBox(height: kSpace16),
          if (widget.current) ...[
            _field(
              _current,
              'Current password',
              error: _noCurrent ?? wrong,
              focus: true,
            ),
            const SizedBox(height: kSpace12),
          ],
          _field(
            _password,
            widget.current || widget.repeat ? 'New password' : 'Password',
            error: _noPassword ?? (widget.current ? null : wrong),
            focus: !widget.current,
          ),
          if (widget.repeat) ...[
            const SizedBox(height: kSpace12),
            _field(_again, 'Repeat password', error: _mismatch),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _done, child: Text(widget.action)),
      ],
    );
  }
}

/// The dialog that sets the Anthorum password.
AnthorumPasswordDialog setAnthorumPasswordDialog() =>
    const AnthorumPasswordDialog(
      title: 'Set Anthorum password',
      message:
          'Saved passwords then travel inside the Anthorum folder, locked. '
          'Forgetting it loses only the saved passwords, never pages.',
      action: 'Set',
      repeat: true,
    );

/// The ask before the lock goes off: it says what is lost, and the password
/// must be typed (the shared removal rule, docs/design-system.md → Removing).
AnthorumPasswordDialog removeAnthorumPasswordDialog({bool wrong = false}) =>
    AnthorumPasswordDialog(
      title: 'Remove Anthorum password',
      message:
          'Saved passwords then stay on this device only; a copy of '
          'the folder no longer carries them.',
      action: 'Remove',
      wrong: wrong,
    );

/// The dialog that opens a copied folder on a new computer.
AnthorumPasswordDialog unlockAnthorumDialog({bool wrong = false}) =>
    AnthorumPasswordDialog(
      title: 'Unlock saved passwords',
      message:
          'This Anthorum folder keeps its saved passwords locked. '
          'Type the Anthorum password once on this device.',
      action: 'Unlock',
      wrong: wrong,
    );
