import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show DamagedBackup, NewerVaultFormat, UnreadableSettings;

import 'diagnostics/app_log.dart';
import 'keychain_fallback.dart' show SecretNotKept;

/// The vault the recording was made in is not the one that is open.
class OtherVaultOpen implements Exception {
  const OtherVaultOpen();
}

/// The person may only read the open vault; [said] tells them so.
class ReadsOnlyVault implements Exception {
  const ReadsOnlyVault(this.said);
  final String said;

  @override
  String toString() => said;
}

/// Something on this computer was set up by hand, so the app leaves it as it
/// is; [said] names it and what to do.
class SetUpByHand implements Exception {
  const SetUpByHand(this.said);
  final String said;

  @override
  String toString() => said;
}

/// What a person reads when something failed: "Could not save the note. The
/// disk is full. Free some space, then try again."
///
/// [doing] is what the app tried, as a verb: 'save the note'. The raw error is
/// never part of it; it belongs in the app log and behind a Details button,
/// which `showError` and `guarded` (ds/guarded.dart) take care of.
String errorText(Object error, {required String doing}) {
  final cause = errorCause(error);
  return cause == null ? 'Could not $doing.' : 'Could not $doing. $cause';
}

/// How the status line starts when a vault did not open or a page was not
/// saved. The home screen shows its banner by these words: write and look for
/// them with these only.
const kOpenFailed = 'Open failed';
const kSaveFailed = 'Save failed';

/// A status line that says what stopped and why: "Save failed: The disk is
/// full. Free some space, then try again." The raw error goes to the app log.
/// Errors the app raises itself carry a sentence for the person.
String failedLine(String what, Object error, [StackTrace? stack]) {
  unawaited(AppLog.instance?.record(what, error, stack));
  final cause = switch (error) {
    StateError(message: final said) => said,
    FormatException(message: final said) => said,
    _ => errorCause(error),
  };
  return '$what: ${cause ?? 'Try again.'}';
}

/// Why it failed and what to try, in plain words; null when the error says
/// nothing a person can use.
String? errorCause(Object error) {
  if (isDiskFull(error)) {
    return 'The disk is full. Free some space, then try again.';
  }
  // The file windows of Linux come from the desktop, over D-Bus.
  if ('$error'.contains('org.freedesktop.portal')) {
    return 'This computer has no file window for apps. Install '
        'xdg-desktop-portal, then try again.';
  }
  return switch (error) {
    OtherVaultOpen() =>
      'The recording is kept and belongs to the other vault. '
          'Open that vault, then try again.',
    // Their texts are written for the person.
    ReadsOnlyVault() ||
    SetUpByHand() ||
    UnreadableSettings() ||
    NewerVaultFormat() ||
    DamagedBackup() ||
    SecretNotKept() => '$error',
    PathNotFoundException() => 'The file or folder is no longer there.',
    FileSystemException() when _notAllowed(error) =>
      'Anthorum is not allowed to use that file or folder.',
    FileSystemException() when _inUse(error) =>
      'Another program has the file open. Close it there, then try again.',
    FileSystemException() => 'A file could not be read or saved. Try again.',
    TlsException() => "The server's security certificate could not be checked.",
    SocketException() =>
      'There is no connection. Check the network, then try again.',
    TimeoutException() => 'It took too long. Try again.',
    HttpException() =>
      'The server did not answer as expected. Try again later.',
    _ => null,
  };
}

/// True when a write failed because no space is left.
bool isDiskFull(Object error) {
  // 28 on Linux, Android and Apple; 39 and 112 on Windows. Android's folder
  // access gives the words only.
  final code = error is FileSystemException ? error.osError?.errorCode : null;
  final text = '$error';
  return code == 28 ||
      Platform.isWindows && (code == 39 || code == 112) ||
      text.contains('ENOSPC') ||
      text.contains('No space left');
}

bool _notAllowed(FileSystemException error) =>
    error is PathAccessException ||
    // Not permitted, denied, read-only disk; on Windows 5 is denied.
    (Platform.isWindows ? const {5, 19} : const {1, 13, 30}).contains(
      error.osError?.errorCode,
    );

bool _inUse(FileSystemException error) =>
    Platform.isWindows && const {32, 33}.contains(error.osError?.errorCode);
