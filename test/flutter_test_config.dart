import 'dart:async';
import 'dart:io';

import 'package:anthorum/typst_body_check.dart';

import 'support/design_shots.dart';
import 'support/typst_body_cli.dart';

/// Runs before every test file. With DESIGN_SHOTS every menu, sheet,
/// dialog and page the tests open is photographed and measured (tool/persona_audit/design_shots.py).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  typstBodyCheck = checkTypstBodyWithCli;
  final dir = Platform.environment['DESIGN_SHOTS'];
  if (dir != null && dir.isNotEmpty) await startDesignShots(dir);
  await testMain();
}
