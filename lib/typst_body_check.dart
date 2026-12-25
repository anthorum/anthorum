import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/helper_name.dart';
import 'package:typst_flutter/typst_flutter.dart';

/// Stand-in for `/_system/tylog.typ` when checking that a moved body compiles:
/// every helper a body uses takes any arguments (`ref-note("x")[Label]`, tasks
/// with named fields). The old one-argument `ref-note(id)` rejected every page
/// with an ordinary labelled link.
const typstHelperStub =
    '#let _stub(..args) = [Reference]\n'
    '#let ref-note = _stub\n'
    '#let task = _stub\n'
    '#let attachment = _stub\n'
    '#let date-ref = _stub\n'
    '#let tag = _stub\n';

/// [body] as a file of its own: what [typstBodyCheck] compiles.
String typstBodySource(String body) =>
    '#import "/_system/$helperName.typ" as $helperName\n$body';

/// Throws when Typst can't compile a page's body without its header. Unit
/// tests have no native Typst and set the command line one
/// (test/flutter_test_config.dart).
Future<void> Function(String body) typstBodyCheck = _compile;

Future<void> _compile(String body) async {
  final compiler = await TypstCompiler.create();
  try {
    final document = await compiler.compile(
      source: typstBodySource(body),
      files: {
        '/_system/$helperName.typ': Uint8List.fromList(
          utf8.encode(typstHelperStub),
        ),
      },
    );
    document.dispose();
  } finally {
    compiler.dispose();
  }
}
