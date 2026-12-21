import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/diagnostics/redact.dart';

void main() {
  test('redacts the home path in either slash direction, ignoring case', () {
    expect(
      redactHomePaths(
        r'C:\Users\alex\Vault\a.typ c:/users/ALEX/notes.txt /Users/sam/file',
        r'C:\Users\alex',
      ),
      r'~\Vault\a.typ ~/notes.txt /Users/sam/file',
    );
    // JSON logs escape backslashes.
    expect(
      redactHomePaths(r'{"path":"C:\\Users\\alex\\Vault"}', r'C:\Users\alex'),
      r'{"path":"~\\Vault"}',
    );
    expect(redactHomePaths('/Users/alex/file', '/Users/alex/'), '~/file');
    expect(redactHomePaths('/Users/alex', null), '/Users/alex');
  });
}
