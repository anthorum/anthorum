import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_run.dart';

void main() {
  test(
    'on macOS the healer name is the Bonjour name, not the network hostname',
    () {
      final bonjour = Process.runSync('/usr/sbin/scutil', [
        '--get',
        'LocalHostName',
      ]).stdout.toString().trim();
      expect(healHost(), '$bonjour.local');
    },
    skip: Platform.isMacOS ? false : 'macOS only',
  );
}
