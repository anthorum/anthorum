import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

// 120x60 grey PNG (valid: the precache below decodes it).
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAHgAAAA8CAIAAAAiz+n/AAAAxElEQVR4nO3OMQEAAAiAMKIb3RZy4BKMeSewAxXYgQrsQAV2oAI7UIEdqMAOVGAHKrADFdiBCuxABXagAjtQgR2owA5UYAcqsAMV2IEK7EAFdqACO1CBHajADlRgByqwAxXYgQrsQAV2oAI7UIEdqMAOVGAHKrADFdiBCuxABXagAjtQgR2owA5UYAcqsAMV2IEK7EAFdqACO1CBHajADlRgByqwAxXYgQrsQAV2oAI7UIEdqMAOVGAHKrADFdiBCuxAxQKNqTJ3j3qEvgAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('mixed list image takes a full line before following text', (
    tester,
  ) async {
    const source =
        '- 10:49 #tylog.attachment("/assets/s.png", kind: "image")[#align(center, image("/assets/s.png", width: 60%))]error on windows';
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
      imageResolver: (_) async => _png,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(find.byType(Image)).image,
        tester.element(find.byType(Image)),
      ),
    );
    await tester.pumpAndSettle();

    final imageRect = tester.getRect(find.byType(Image));
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    final start = controller.text.indexOf('error');
    final box = editable
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + 5),
        )
        .first;
    final errorTopLeft = editable.localToGlobal(Offset(box.left, box.top));
    // "error" starts its own line below the picture, at the line start.
    expect(errorTopLeft.dy, greaterThanOrEqualTo(imageRect.bottom));
    expect(errorTopLeft.dx, closeTo(editable.localToGlobal(Offset.zero).dx, 2));
  });
}
