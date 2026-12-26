import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  test('known acronyms stay upper case in labels made from keys', () {
    expect(fieldTitle(null, 'llm_provider'), 'LLM provider');
    expect(fieldTitle(null, 'url'), 'URL');
    expect(fieldTitle(null, 'source_id'), 'Source ID');
    expect(fieldTitle(null, 'organization'), 'Organization');
  });
}
