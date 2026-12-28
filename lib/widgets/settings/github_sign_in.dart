// Surface: settingsExtensions
import 'dart:async';
import 'dart:io' show IOException;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../github/github_auth.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/github_client.dart';
import 'package:anthorum_ui/secure_storage.dart' show SecretNotKept;
import 'package:anthorum_ui/ds/constants.dart';

String _reason(Object error) => switch (error) {
  GitHubAuthError() => 'GitHub no longer accepts this sign-in. Sign in again.',
  SecretNotKept() => '$error',
  IOException() || TimeoutException() =>
    'Could not reach GitHub. Check your internet connection.',
  _ => 'GitHub did not answer as expected. Try again later.',
};

// Frame: github_sign_in_code
class GitHubSignIn extends StatefulWidget {
  const GitHubSignIn({
    super.key,
    this.auth,
    this.resolveToken,
    this.client,
    this.openUrl,
    this.onChanged,
  });
  final GitHubAuth? auth;
  final Future<String?> Function()? resolveToken;
  final GitHubClient Function(String)? client;
  final Future<bool> Function(Uri)? openUrl;
  final VoidCallback? onChanged;

  @override
  State<GitHubSignIn> createState() => _GitHubSignInState();
}

class _GitHubSignInState extends State<GitHubSignIn> {
  late final GitHubAuth auth = widget.auth ?? GitHubAuth();
  String? login;
  bool cli = false;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final stored = await auth.token();
      final token = stored == null || stored.isEmpty
          ? await (widget.resolveToken?.call() ??
                githubToken(readToken: () async => null))
          : stored;
      final user = token == null
          ? null
          : await (widget.client?.call(token) ?? GitHubClient(token))
                .currentUser();
      if (mounted) {
        setState(() {
          login = user?['login'] as String?;
          cli = token != null && (stored == null || stored.isEmpty);
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = _reason(e));
    }
  }

  Future<void> _signIn() async {
    setState(() {
      busy = true;
      error = null;
    });
    var dialogOpen = false;
    BuildContext? dialogContext;
    void closeDialog() {
      final open = dialogContext;
      if (dialogOpen && open != null && open.mounted) Navigator.of(open).pop();
    }

    try {
      final code = await auth.requestDeviceCode();
      if (!mounted) return;
      // The code stays on screen until GitHub accepts it or the user cancels:
      // opening the browser on its own hid the code before it could be read
      // (EXT.2). The button copies it first, so the GitHub page only needs a
      // paste.
      dialogOpen = true;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (context) {
            dialogContext = context;
            return GitHubCodeDialog(code: code, openUrl: widget.openUrl);
          },
        ).whenComplete(() => dialogOpen = false),
      );
      await auth.pollForToken(code, isCancelled: () => !dialogOpen);
      closeDialog();
      await _load();
      widget.onChanged?.call();
    } catch (e) {
      closeDialog();
      if (mounted && !(e is GitHubDeviceFlowError && e.code == 'cancelled')) {
        setState(
          () => error = e is GitHubDeviceFlowError
              ? switch (e.code) {
                  'GITHUB_CLIENT_ID is not configured' =>
                    'Phone sign-in is not set up in this build. Public repos work without signing in.',
                  'expired_token' =>
                    'The code expired before GitHub got it. Try again.',
                  'access_denied' => 'Sign-in was declined on GitHub.',
                  _ => _reason(e),
                }
              : _reason(e),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.account_circle_outlined),
    title: Text(login == null ? 'Sign in with GitHub' : 'GitHub: $login'),
    subtitle: error != null
        ? Text(error!)
        : cli
        ? const Text('Using GitHub CLI login')
        : busy
        ? const Text('Connecting…')
        : null,
    onTap: login == null && !busy ? _signIn : null,
    trailing: login != null && !cli
        ? TextButton(
            onPressed: busy
                ? null
                : () => guarded(context, 'sign out of GitHub', () async {
                    await auth.clear();
                    await _load();
                    widget.onChanged?.call();
                    return true;
                  }),
            child: const Text('Sign out'),
          )
        : null,
  );
}

// Frame: github_sign_in_code
/// The device code, large, with one action that copies it and opens GitHub's
/// page for it. GitHub's page asks for the code; it cannot be passed in a link.
class GitHubCodeDialog extends StatefulWidget {
  const GitHubCodeDialog({super.key, required this.code, this.openUrl});
  final DeviceCodeResponse code;
  final Future<bool> Function(Uri)? openUrl;

  @override
  State<GitHubCodeDialog> createState() => _GitHubCodeDialogState();
}

class _GitHubCodeDialogState extends State<GitHubCodeDialog> {
  String hint = 'Copy this code, then paste it on the GitHub page.';

  Future<void> _copyAndOpen() async {
    await Clipboard.setData(ClipboardData(text: widget.code.userCode));
    final uri = Uri.parse(widget.code.verificationUri);
    var opened = false;
    try {
      opened =
          await (widget.openUrl?.call(uri) ??
              launchUrl(uri, mode: LaunchMode.externalApplication));
    } catch (_) {}
    if (!mounted) return;
    setState(
      () => hint = opened
          ? 'Code copied. Paste it on the GitHub page, then come back here.'
          : 'Code copied. Open ${widget.code.verificationUri} and paste it.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Sign in with GitHub'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(hint),
          const SizedBox(height: kSpace16),
          SelectableText(
            widget.code.userCode,
            key: const ValueKey('github-user-code'),
            style: theme.textTheme.headlineMedium,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _copyAndOpen,
          child: const Text('Copy and open GitHub'),
        ),
      ],
    );
  }
}
