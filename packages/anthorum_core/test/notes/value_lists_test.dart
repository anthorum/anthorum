import 'package:anthorum_core/src/values.dart';
import 'package:test/test.dart';

void main() {
  test('a value that is no list counts as an empty one (25.11)', () {
    expect(stringList('one'), isEmpty);
    expect(stringList({'a': 1}), isEmpty);
    expect(stringList(3), isEmpty);
    expect(stringList(null), isEmpty);
    expect(stringList(['a', 1]), ['a', '1']);
  });
}
