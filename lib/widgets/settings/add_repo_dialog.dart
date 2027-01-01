import 'dart:async';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/widgets/extension_error.dart';
import 'package:material_ui/material_ui.dart';

typedef RepoSource = ({String repo, String ref, String? subdir});

/// Asks for a GitHub repository and closes only once [defaultBranch] found it:
/// what was typed stays until then.
Future<RepoSource?> askGitHubRepo(
  BuildContext context, {
  required Future<String> Function(String repo) defaultBranch,
}) {
  var repo = '', ref = '', subdir = '';
  String? error;
  var busy = false;
  return showDialog<RepoSource>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) {
        Future<void> add() async {
          setState(() {
            busy = true;
            error = null;
          });
          try {
            final name = repo.trim();
            if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(name)) {
              throw const FormatException('Enter owner/repo');
            }
            final branch = await defaultBranch(name);
            if (!context.mounted) return;
            Navigator.pop<RepoSource>(context, (
              repo: name,
              ref: ref.trim().isEmpty ? branch : ref.trim(),
              subdir: subdir.trim().isEmpty ? null : subdir.trim(),
            ));
          } catch (problem, stack) {
            unawaited(
              AppLog.instance?.record('find a repository', problem, stack),
            );
            if (!context.mounted) return;
            setState(() {
              busy = false;
              error = extensionErrorText(problem);
            });
          }
        }

        return AlertDialog(
          scrollable: true,
          title: const Text('Add GitHub repo'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                enabled: !busy,
                onChanged: (text) => repo = text,
                decoration: InputDecoration(
                  border: kFieldBorder,
                  labelText: 'GitHub address',
                  helperText: 'For example name/project',
                  errorText: error,
                  errorMaxLines: 3,
                ),
              ),
              TextField(
                enabled: !busy,
                onChanged: (text) => ref = text,
                decoration: const InputDecoration(
                  border: kFieldBorder,
                  labelText: 'Ref (optional)',
                ),
              ),
              TextField(
                enabled: !busy,
                onChanged: (text) => subdir = text,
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
              onPressed: busy ? null : () => unawaited(add()),
              child: const Text('Add'),
            ),
          ],
        );
      },
    ),
  );
}
