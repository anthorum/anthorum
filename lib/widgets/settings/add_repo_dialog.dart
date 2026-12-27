import 'dart:async';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/widgets/extension_error.dart';
import 'package:material_ui/material_ui.dart';

typedef RepoSource = ({String repo, String ref, String? subdir});

/// Asks for a GitHub repository and closes only once [defaultBranch] found it:
/// what was typed stays until then.
class AddRepoDialog extends StatefulWidget {
  const AddRepoDialog({super.key, required this.defaultBranch});

  final Future<String> Function(String repo) defaultBranch;

  @override
  State<AddRepoDialog> createState() => _AddRepoDialogState();
}

class _AddRepoDialogState extends State<AddRepoDialog> {
  final _repo = TextEditingController();
  final _ref = TextEditingController();
  final _subdir = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _repo.dispose();
    _ref.dispose();
    _subdir.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _repo.text.trim();
    final ref = _ref.text.trim();
    final subdir = _subdir.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(name)) {
        throw const FormatException('Enter owner/repo');
      }
      final branch = await widget.defaultBranch(name);
      if (!mounted) return;
      Navigator.pop<RepoSource>(context, (
        repo: name,
        ref: ref.isEmpty ? branch : ref,
        subdir: subdir.isEmpty ? null : subdir,
      ));
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('find a repository', error, stack));
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = extensionErrorText(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add GitHub repo'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _repo,
          decoration: InputDecoration(
            border: kFieldBorder,
            labelText: 'GitHub address, for example name/project',
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
        TextField(
          controller: _ref,
          decoration: const InputDecoration(
            border: kFieldBorder,
            labelText: 'Ref (optional)',
          ),
        ),
        TextField(
          controller: _subdir,
          decoration: const InputDecoration(
            border: kFieldBorder,
            labelText: 'Subdirectory (optional)',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : () => unawaited(_add()),
        child: const Text('Add'),
      ),
    ],
  );
}
