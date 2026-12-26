import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/share_spaces.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a HEIC picture goes as PNG', (tester) async {
    await tester.runAsync(() async {
      final picture = await File('browser/icon128.png').readAsBytes();
      final (name, bytes) = await pictureToSend('IMG_1.HEIC', picture);
      expect(name, 'IMG_1.png');
      expect(bytes.sublist(1, 4), utf8.encode('PNG'));
      final broken = Uint8List.fromList([1, 2]);
      expect(await pictureToSend('a.heic', broken), ('a.heic', broken));
    });
  });
}
