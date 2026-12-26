// W63.1 (#48.4): one rule for vault paths — a Windows drive letter is not a
// vault-relative path, whichever validator is asked.
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('validateVaultPath refuses drive-letter paths', () {
    for (final path in ['C:/notes/x.typ', 'd:/a.typ']) {
      expect(() => validateVaultPath(path), throwsArgumentError, reason: path);
      expect(isSafeVaultPath(path), isFalse, reason: path);
    }
  });

  test('ordinary paths, including a colon later on, still pass', () {
    for (final path in ['notes/x.typ', 'notes/Re: plan.typ', 'C/x.typ']) {
      expect(validateVaultPath(path), path);
      expect(isSafeVaultPath(path), isTrue, reason: path);
    }
  });
}
