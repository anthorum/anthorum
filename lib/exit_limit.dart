// Feature: pages
import 'dart:ffi';
import 'dart:io';

/// Lets the system end this process after [limit] at the latest.
///
/// For the moment after the last Dart work of a quit: closing the engine waits
/// for every background worker, and one that is stuck in a file call (a folder
/// macOS asks permission for, a server that went away) never answers. No Dart
/// timer runs any more then; the system's own `alarm` does. Whole seconds.
/// Windows has none: there this does nothing.
void endProcessWithin(Duration limit) {
  if (Platform.isWindows) return;
  DynamicLibrary.process()
      .lookupFunction<Uint32 Function(Uint32), int Function(int)>('alarm')(
    limit.inSeconds,
  );
}
