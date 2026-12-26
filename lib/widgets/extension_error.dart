import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import '../github/github_client.dart' show GitHubAuthError, GitHubHttpError;
import 'package:anthorum_ui/ds/snack.dart';

/// What went wrong with an extension or its source, in words: never an
/// exception's class name.
String extensionErrorText(Object error) => switch (error) {
  FormatException(message: 'Enter owner/repo') =>
    'Type the repository as owner/name, for example octocat/hello-world.',
  // Ours are written for the person; one with a source comes from a parser.
  FormatException(:final message, source: null) => message,
  FormatException() => 'A file in it is damaged.',
  StateError(:final message) when !_fromDart.contains(message) => message,
  GitHubAuthError() => 'Sign in with GitHub again.',
  GitHubHttpError(statusCode: 404) =>
    'GitHub did not find it. Check the name, and sign in if it is private.',
  GitHubHttpError() => 'GitHub did not accept the request. Try again later.',
  _ when isDiskFull(error) => errorCause(error)!,
  IOException() ||
  TimeoutException() => 'Could not reach the folder or the network. Try again.',
  _ => 'Try again.',
};

const _fromDart = {'No element', 'Too many elements'};

/// Says that [doing] ('install Habits') failed, in the words of
/// [extensionErrorText]; the raw [error] goes to the app log.
void showExtensionError(
  BuildContext context,
  String doing,
  Object error,
  StackTrace stack,
) {
  if (error is UnreadableSettings) {
    showError(ScaffoldMessenger.of(context), doing, error, stack: stack);
    return;
  }
  unawaited(AppLog.instance?.record(doing, error, stack));
  showSnack(context, 'Could not $doing. ${extensionErrorText(error)}');
}
