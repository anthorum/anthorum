import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/board_pdf.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const board = Board(
    id: 'b1',
    title: 'Print board',
    layout: 'free',
    cards: [BoardCard(id: 'c1', type: 'note', ref: 'n1', x: 10, y: 20)],
  );
  String titleOf(String ref) => 'Title for $ref';
  String bodyOf(String ref) => 'Body for $ref';
  final pdfBytes = Uint8List.fromList([37, 80, 68, 70]);

  test(
    'builds the board source and passes it and files to the compiler',
    () async {
      final files = <String, Uint8List>{
        'assets/image.png': Uint8List.fromList([1, 2, 3]),
      };
      String? recordedSource;
      Map<String, Uint8List>? recordedFiles;
      String? recordedPaper;

      final result = await boardPdfBytes(
        board,
        files: files,
        titleOf: titleOf,
        bodyOf: bodyOf,
        compile: ({required source, required files, paper = 'a4'}) async {
          recordedSource = source;
          recordedFiles = files;
          recordedPaper = paper;
          return pdfBytes;
        },
      );

      expect(
        recordedSource,
        boardTypstSource(
          boardDiagramData(board, titleOf: titleOf, bodyOf: bodyOf),
        ),
      );
      expect(recordedPaper, 'a4');
      expect(identical(recordedFiles, files), isTrue);
      expect(recordedFiles, files);
      expect(identical(result, pdfBytes), isTrue);
    },
  );

  test('works when bodyOf is omitted', () async {
    String? recordedSource;
    final result = await boardPdfBytes(
      board,
      files: const {},
      titleOf: titleOf,
      compile: ({required source, required files, paper = 'a4'}) async {
        recordedSource = source;
        return pdfBytes;
      },
    );

    expect(
      recordedSource,
      boardTypstSource(boardDiagramData(board, titleOf: titleOf)),
    );
    expect(identical(result, pdfBytes), isTrue);
  });

  test('propagates compiler errors', () async {
    await expectLater(
      boardPdfBytes(
        board,
        files: const {},
        titleOf: titleOf,
        compile: ({required source, required files, paper = 'a4'}) async {
          throw StateError('compile failed');
        },
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'compile failed',
        ),
      ),
    );
  });
}
