import 'dart:convert';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('a mentions record exposes its request hash', () {
    final mentions = EnrichMentions.tryParse({
      'schema': 1,
      'note': 'daily/d.typ',
      'content_sha': 'c',
      'request_sha': 'r1',
    })!;
    expect(mentions.requestSha, 'r1');
  });

  test('a decision pins the record it reviewed and reads it back', () {
    const event = EnrichFeedback(
      surface: 'André',
      entity: 'silva',
      accepted: true,
      note: 'daily/d.typ',
      at: '2026-12-10',
      reviewed: 'r1',
    );
    final line = jsonEncode(event.toJson());
    expect(jsonDecode(line)['reviewed'], 'r1');
    expect(EnrichFeedback.parseLedger(line).single.reviewed, 'r1');
  });
}
