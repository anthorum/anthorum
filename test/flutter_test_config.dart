import 'dart:async';
import 'dart:io';

import 'support/design_shots.dart';

/// Runs before every test file. Without DESIGN_SHOTS nothing changes; with it, every menu, sheet,
/// dialog and page the tests open is photographed and measured (tool/persona_audit/design_shots.py).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final dir = Platform.environment['DESIGN_SHOTS'];
  if (dir != null && dir.isNotEmpty) await startDesignShots(dir);
  await testMain();
}
