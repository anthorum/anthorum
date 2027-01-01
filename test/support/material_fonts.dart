import 'dart:io';

import 'package:flutter/services.dart';

/// Roboto and the icons from the Flutter SDK, for a picture with real text.
Future<void> loadMaterialFonts({String family = 'Roboto'}) async {
  final cache =
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
  Future<ByteData> bytes(String name) async =>
      ByteData.sublistView(File('$cache/$name').readAsBytesSync());
  await (FontLoader(family)
        ..addFont(bytes('Roboto-Regular.ttf'))
        ..addFont(bytes('Roboto-Medium.ttf')))
      .load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(bytes('MaterialIcons-Regular.otf'))).load();
}
