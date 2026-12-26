import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;

import 'package:anthorum_ui/error_text.dart';

/// Why an import stopped, in plain words. Importing the same file again goes
/// on where it stopped.
String importErrorText(Object error) {
  if (isDiskFull(error)) {
    return 'The disk is full. Free some space, then import it again.';
  }
  if (error is IOException ||
      error is TimeoutException ||
      error is PlatformException) {
    return 'A file could not be read or saved. Import it again to go on.';
  }
  return 'Something went wrong. Import it again to go on.';
}
