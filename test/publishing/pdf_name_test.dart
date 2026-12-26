import 'package:anthorum_core/safe_file_name.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/open_page.dart';

Future<String?> _share(WidgetTester tester, String? title) async {
  String? shared;
  final home = await openPage(
    tester,
    title: title,
    onSharePdf: (name, _) async => shared = name,
  );
  home.workspace.typstPackagesReady = true;
  await home.sharePdfForTesting();
  await tester.pumpAndSettle();
  await tester.pumpWidget(const SizedBox());
  return shared;
}

void main() {
  testWidgets('the PDF of a page is named after its title', (tester) async {
    expect(
      await _share(tester, 'Garden: beds / spring'),
      'Garden - beds - spring',
    );
  });

  testWidgets('without a title the file name is used', (tester) async {
    expect(await _share(tester, null), '2026-03-04');
    expect(await _share(tester, '  '), '2026-03-04');
  });

  test('a file name from a title fits every file system', () {
    expect(exportFileStem(r'a/b\c:d'), 'a-b-c-d');
    expect(exportFileStem('', fallback: 'page'), 'page');
    expect(exportFileStem(' ?? ', fallback: 'page'), 'page');
    expect(exportFileStem(''), 'untitled');
    expect(exportFileStem('line\nbreak'), 'line-break');
    expect(exportFileStem('a' * 400).length, 150);
    // Cut by bytes and never inside a character.
    expect(exportFileStem('я' * 400), 'я' * 75);
    expect(exportFileStem('🌱' * 100), '🌱' * 37);
  });
}
