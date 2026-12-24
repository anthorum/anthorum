import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;

/// Why an import stopped, in plain words. Importing the same file again goes
/// on where it stopped.
String importErrorText(Object error) {
  final text = '$error';
  // 28 on Linux, Android and Apple; 39 and 112 on Windows. Android's folder
  // access gives the words only.
  final code = error is FileSystemException ? error.osError?.errorCode : null;
  if (code == 28 ||
      Platform.isWindows && (code == 39 || code == 112) ||
      text.contains('ENOSPC') ||
      text.contains('No space left')) {
    return 'The disk is full. Free some space, then import it again.';
  }
  if (error is IOException ||
      error is TimeoutException ||
      error is PlatformException) {
    return 'A file could not be read or saved. Import it again to go on.';
  }
  return 'Something went wrong. Import it again to go on.';
}
