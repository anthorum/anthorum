import '../board.dart';

BoardCard umlClassCard({required String id, required String name, List<String> fields = const [], List<String> methods = const [], num x = 0, num y = 0}) {
  final rows = [...fields, ...methods];
  // The name is bold: about a fifth wider than a row.
  var longest = (name.length * 1.2).ceil();
  for (final row in rows) {
    if (row.length > longest) longest = row.length;
  }
  final width = 8 * longest + 24;
  final height = 28 + 20 * rows.length;
  return BoardCard(
    id: id,
    type: 'record',
    text: name,
    x: x,
    y: y,
    w: width < 160 ? 160 : width,
    h: height < 48 ? 48 : height,
    extra: {
      'rows': rows,
      'sections': fields.isNotEmpty && methods.isNotEmpty ? [fields.length] : <int>[],
    },
  );
}
