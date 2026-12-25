import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('parses an id without a shape', () {
    expect(parseFlowNode('A'), const MermaidNode('A', 'A'));
  });

  test('parses a rectangular node', () {
    expect(parseFlowNode('A[Start]'), const MermaidNode('A', 'Start'));
  });

  test('parses a round node', () {
    expect(
      parseFlowNode('B(Round)'),
      const MermaidNode('B', 'Round', shape: 'round'),
    );
  });

  test('parses a diamond node', () {
    expect(
      parseFlowNode('C{Choice}'),
      const MermaidNode('C', 'Choice', shape: 'diamond'),
    );
  });

  test('parses a circle node', () {
    expect(
      parseFlowNode('D((Circle))'),
      const MermaidNode('D', 'Circle', shape: 'circle'),
    );
  });

  test('parses a stadium node', () {
    expect(
      parseFlowNode('E([Stadium])'),
      const MermaidNode('E', 'Stadium', shape: 'stadium'),
    );
  });

  test('parses a flag node', () {
    expect(
      parseFlowNode('F>Flag]'),
      const MermaidNode('F', 'Flag', shape: 'flag'),
    );
  });

  test('removes one pair of surrounding quotes from a label', () {
    expect(
      parseFlowNode('G["Quoted [x]"]'),
      const MermaidNode('G', 'Quoted [x]'),
    );
  });

  test('trims token and label whitespace', () {
    expect(parseFlowNode('  H[ spaced ]  '), const MermaidNode('H', 'spaced'));
  });

  test('rejects an empty token', () {
    expect(parseFlowNode(''), isNull);
  });

  test('rejects a token that does not start with an id', () {
    expect(parseFlowNode('--> x'), isNull);
  });

  test('rejects an unclosed shape', () {
    expect(parseFlowNode('A[unclosed'), isNull);
  });

  test('rejects nested hexagonal brackets', () {
    expect(parseFlowNode('A{{hex}}'), isNull);
  });

  test('rejects trailing text after a shape', () {
    expect(parseFlowNode('A[x] y'), isNull);
  });
}
