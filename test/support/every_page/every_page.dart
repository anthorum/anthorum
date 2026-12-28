// A way in, with made-up data, for every page that the made-up vault alone
// doesn't open: a second device, a share, a conflict, a project on GitHub.
// The every-button test (integration_test/every_button_test.dart) starts at
// each of them on the phone; test/app_shell/every_page_test.dart opens each without one.
import 'dart:async';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'devices.dart';
import 'notes.dart';
import 'outside.dart';
import 'pdf.dart';
import 'tables.dart';
import 'tools.dart';

/// Opens the page over the one that [context] belongs to. The future ends
/// when the page is asked for, not when it closes.
typedef OpenPage = Future<void> Function(BuildContext context);

/// By the name of the page's class.
final Map<String, OpenPage> everyPage = {
  ...devicePages,
  ...notePages,
  ...outsidePages,
  ...pdfPages,
  ...tablePages,
  ...toolPages,
};

Future<void> openPage(BuildContext context, Widget page) async {
  unawaited(
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => page)),
  );
}

Future<void> openSheet(BuildContext context, Widget sheet) async {
  unawaited(
    showAppSheet<Object?>(
      context,
      isScrollControlled: true,
      builder: (_) => sheet,
    ),
  );
}

Future<void> openDialog(BuildContext context, Widget dialog) async {
  unawaited(showDialog<Object?>(context: context, builder: (_) => dialog));
}
