/// Whether this is a computer or a phone, asked in one place.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// The app runs on a computer: files, folders and other programs are there.
bool get isDesktopPlatform =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

/// The screen behaves like one of a computer (mouse, keyboard). A test can
/// set it apart from the machine it runs on.
bool isDesktopTarget([TargetPlatform? platform]) =>
    switch (platform ?? defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      _ => false,
    };
