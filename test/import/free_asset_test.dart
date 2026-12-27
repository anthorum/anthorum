import 'package:anthorum/free_asset.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a new name that was another picture\'s old one is not renamed twice',
    () {
      expect(
        withMovedPaths('"/b/image.jpg" "/b/image-2.jpg" "/b/other.jpg"', {
          'b/image.jpg': 'b/image-2.jpg',
          'b/image-2.jpg': 'b/image-2-2.jpg',
        }),
        '"/b/image-2.jpg" "/b/image-2-2.jpg" "/b/other.jpg"',
      );
    },
  );
}
