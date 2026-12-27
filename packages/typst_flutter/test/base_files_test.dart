import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/src/compiler.dart';

void main() {
  List<String> messages(Map<String, List<int>> files) => [
    for (final message in baseFileMessages({
      for (final e in files.entries) e.key: Uint8List.fromList(e.value),
    }, limit: 4))
      [for (final file in message) '${file.path} ${file.bytes}'].join(' + '),
  ];

  test('small files share a message, a large one comes in parts', () {
    expect(
      messages({
        'a': [1, 2],
        'empty': [],
        'b': [3, 4],
        'large': [1, 2, 3, 4, 5, 6, 7, 8, 9],
        'c': [5],
      }),
      [
        'a [1, 2] + empty [] + b [3, 4]',
        'large [1, 2, 3, 4]',
        'large [5, 6, 7, 8]',
        'large [9] + c [5]',
      ],
    );
    expect(messages({}), isEmpty);
  });
}
