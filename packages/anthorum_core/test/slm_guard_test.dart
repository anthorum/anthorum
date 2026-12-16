import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const llm = HeldOutScore(tp: 40, fp: 10, fn: 10, tn: 40);

  test('keeps an identical small model', () {
    final result = slmGuard(llm: llm, slm: llm);
    expect(result.keep, isTrue);
    expect(result.reason, 'matches the general model on 100 held-out cases');
  });

  test('keeps a better small model', () {
    final result = slmGuard(
      llm: llm,
      slm: const HeldOutScore(tp: 41, fp: 9, fn: 9, tn: 41),
    );
    expect(result.keep, isTrue);
  });

  test('rejects a small model with lower precision', () {
    final result = slmGuard(
      llm: llm,
      slm: const HeldOutScore(tp: 38, fp: 12, fn: 10, tn: 40),
    );
    expect(result.keep, isFalse);
    expect(result.reason, contains('precision'));
  });

  test('rejects a small model with lower recall', () {
    final result = slmGuard(
      llm: llm,
      slm: const HeldOutScore(tp: 38, fp: 10, fn: 12, tn: 40),
    );
    expect(result.keep, isFalse);
    expect(result.reason, contains('recall'));
  });

  test('keeps precision loss within the accepted margin', () {
    final result = slmGuard(
      llm: llm,
      slm: const HeldOutScore(tp: 40, fp: 11, fn: 10, tn: 39),
    );
    expect(result.keep, isTrue);
  });

  test('rejects too few held-out cases', () {
    const score = HeldOutScore(tp: 7, fp: 7, fn: 7, tn: 8);
    final result = slmGuard(llm: score, slm: score);
    expect(result.keep, isFalse);
    expect(result.reason, 'too few held-out cases (29 of 30)');
  });

  test('rejects models scored on different cases', () {
    final result = slmGuard(
      llm: llm,
      slm: const HeldOutScore(tp: 36, fp: 9, fn: 9, tn: 36),
    );
    expect(result.keep, isFalse);
    expect(result.reason, 'models were scored on different cases');
  });

  test('rejects a small model that proposes nothing', () {
    final result = slmGuard(
      llm: llm,
      slm: const HeldOutScore(tp: 0, fp: 0, fn: 50, tn: 50),
    );
    expect(result.keep, isFalse);
  });
}
