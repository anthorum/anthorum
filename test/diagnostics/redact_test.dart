import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/diagnostics/redact.dart';

void main() {
  test('redacts home paths with either slash direction, ignoring case', () {
    expect(
      redactHomePaths(
        r'C:\Users\alex\Vault\a.typ C:/Users/alex/notes.txt /Users/alex/file',
        r'C:\Users\alex',
      ),
      r'~\Vault\a.typ ~/notes.txt /Users/alex/file',
    );
    expect(redactHomePaths('/Users/alex/file', '/Users/alex'), '~ /Users/alex/file');
  });
}
