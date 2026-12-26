/// A pen stroke of a whiteboard and its points.
library;

/// A point of a stroke, stored as `[x, y, pressure]`.
class InkPoint {
  const InkPoint(this.x, this.y, [this.pressure = 0.5]);
  final num x, y, pressure;

  factory InkPoint.fromJson(List<Object?> json) => InkPoint(
    json[0] as num,
    json[1] as num,
    json.length > 2 ? json[2] as num : 0.5,
  );

  /// Null for a damaged point: not `[x, y]` or `[x, y, pressure]` in finite
  /// numbers. A pressure of another shape reads as unknown.
  static InkPoint? tryParse(Object? json) {
    if (json is! List || json.length < 2) return null;
    final x = json[0], y = json[1];
    final pressure = json.length > 2 ? json[2] : null;
    if (x is! num || y is! num || !x.isFinite || !y.isFinite) return null;
    return InkPoint(
      x,
      y,
      pressure is num && pressure.isFinite ? pressure : 0.5,
    );
  }

  List<num> toJson() => [x, y, pressure];
}

class BoardStroke {
  const BoardStroke({
    required this.id,
    this.tool = 'pen',
    this.color,
    this.width = 2,
    this.points = const [],
    this.dash = false,
    this.group,
    this.locked = false,
    this.extra = const {},
  });

  /// [tool] is `pen` or `highlighter`; a name this version does not know is
  /// kept.
  final String id, tool;
  final String? color, group;
  final num width;
  final List<InkPoint> points;
  final bool dash, locked;
  final Map<String, Object?> extra;

  factory BoardStroke.fromJson(Map<String, Object?> json) {
    final color = json['color'], group = json['group'];
    final id = json['id'], tool = json['tool'];
    final width = json['width'], points = json['points'];
    // A value of the wrong type reads as if it were not there, and a damaged
    // point is left out: one bad stroke must not hide the whole board.
    return BoardStroke(
      id: id is String ? id : '',
      tool: tool is String ? tool : 'pen',
      color: color is String ? color : null,
      width: width is num && width.isFinite && width > 0 ? width : 2,
      points: [
        if (points is List)
          for (final p in points) ?InkPoint.tryParse(p),
      ],
      dash: json['dash'] == true,
      group: group is String ? group : null,
      locked: json['locked'] == true,
      // A value of another shape stays here, to be written back.
      extra: Map.of(json)
        ..removeWhere(
          (key, value) => switch (key) {
            'id' || 'tool' || 'width' || 'points' => true,
            'color' || 'group' => value is String,
            'dash' || 'locked' => value == true,
            _ => false,
          },
        ),
    );
  }

  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'tool': tool,
    if (color != null) 'color': color,
    'width': width,
    'points': [for (final p in points) p.toJson()],
    if (dash) 'dash': true,
    if (group != null) 'group': group,
    if (locked) 'locked': true,
  };

  BoardStroke withPoints(List<InkPoint> points, {String? id}) =>
      _with(id: id, points: points, group: group, locked: locked);
  BoardStroke withGroup(String? group) => _with(group: group, locked: locked);
  BoardStroke withLocked(bool locked) => _with(group: group, locked: locked);

  BoardStroke _with({
    String? id,
    List<InkPoint>? points,
    required String? group,
    required bool locked,
  }) => BoardStroke(
    id: id ?? this.id,
    tool: tool,
    color: color,
    width: width,
    points: points ?? this.points,
    dash: dash,
    group: group,
    locked: locked,
    extra: extra,
  );
}
