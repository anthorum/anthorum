class FrameText {
  const FrameText(this.text, {this.style, this.color, this.prefix = false});
  final String text;
  final String? style; // a Material text style name from the spec, or null
  final String? color; // a palette name from the spec, or null
  final bool prefix; // the screen may add ` · <count>` after the text (chips)

  @override
  bool operator ==(Object other) =>
      other is FrameText &&
      other.text == text &&
      other.style == style &&
      other.color == color;

  @override
  int get hashCode => Object.hash(text, style, color);

  @override
  String toString() => 'FrameText($text, $style, $color)';
}

class FrameDigest {
  const FrameDigest({
    required this.texts,
    required this.icons,
    required this.repeats,
    this.overlayTexts = const [],
  });
  final List<FrameText> texts; // document order: top, body, bottom
  final List<FrameText> overlayTexts;
  final List<String> icons; // icon names, document order
  final Map<String, int>
  repeats; // value of a node's `name` -> how many nodes carry it
}

// Node type -> keys read as text, in reading order. A new node type is one line.
const _textKeys = <String, List<String>>{
  'text': ['v'],
  'mark': ['v'],
  'appbar': ['v', 'sub'],
  'button': ['v'],
  'chip': ['v'],
  'pill': ['v'],
  'badge': ['v'],
  'input': ['label', 'hint', 'v'],
  'tile': ['title', 'sub'],
  'section': ['v', 'action'],
  'segmented': ['items'],
  'tabs': ['items'],
  'snackbar': ['v', 'action'],
  'dialog': ['title'],
  'sheet': ['title', 'sub'],
  'emptystate': ['title', 'hint', 'action'],
  'searchfield': ['hint', 'v'],
  'fab': ['v'],
  'field': ['label', 'v'],
  'recordcard': ['title'],
};

// Node type -> keys that name icons, in reading order.
const _iconKeys = <String, List<String>>{
  'icon': ['v'],
  'iconbtn': ['v'],
  'button': ['icon'],
  'chip': ['icon'],
  'pill': ['icon'],
  'input': ['icon'],
  'fab': ['icon'],
  'emptystate': ['icon'],
  'dialog': ['icon'],
  'appbar': ['leading', 'actions'],
  'tile': ['lead'],
  'segmented': ['icons'],
};

FrameDigest frameDigest(Map<String, Object?> spec) {
  final texts = <FrameText>[];
  final overlayTexts = <FrameText>[];
  final icons = <String>[];
  final repeats = <String, int>{};

  void walk(Object? node, [bool overlay = false]) {
    if (node is String) {
      (overlay ? overlayTexts : texts).add(
        FrameText(node, style: 'bodyMedium'),
      );
      return;
    }
    if (node is List) {
      for (final child in node) {
        walk(child, overlay);
      }
      return;
    }
    if (node is! Map) return;
    final type = node['t'];
    final name = node['name'];
    overlay = overlay || name == 'Side panel';
    if (name is String) repeats[name] = (repeats[name] ?? 0) + 1;
    void add(Object? v, {String? style, String? color, bool prefix = false}) {
      if (v is List) {
        for (final item in v) {
          add(item, style: style, color: color);
        }
      } else if (v is String || v is num) {
        (overlay ? overlayTexts : texts).add(
          FrameText('$v', style: style, color: color, prefix: prefix),
        );
      }
    }

    for (final key in _textKeys[type] ?? const <String>[]) {
      if (type == 'field' && key == 'v') {
        final v = node['v'];
        add(v is List && v.isEmpty || v == null ? '+ add' : v);
      } else if (type == 'text') {
        add(
          node['v'],
          style: node['style'] as String?,
          color: node['color'] as String?,
        );
      } else if (type == 'segmented' && node['labels'] == false) {
        // Icon-only: the items name the tooltips, not visible text.
      } else {
        add(
          node[key],
          // build.py draws the app bar title in `titleStyle` (default titleLarge).
          style: type == 'appbar' && key == 'v'
              ? (node['titleStyle'] as String? ?? 'titleLarge')
              : null,
          prefix: type == 'chip',
        );
      }
    }
    if (type == 'tile') {
      final trail = node['trail'];
      // A trail item without a space is an icon name, anything else is text.
      for (final item in trail is List ? trail : [trail]) {
        if (item is String && !item.contains(' ')) {
          icons.add(item);
        } else {
          add(item);
        }
      }
    }
    for (final key in _iconKeys[type] ?? const <String>[]) {
      final v = node[key];
      if (v is String) icons.add(v);
      if (v is List) icons.addAll(v.whereType<String>());
    }
    if (type == 'gridtable') {
      for (final col in node['cols'] as List? ?? const []) {
        if (col is Map) add(col['title']);
      }
      for (final row in node['rows'] as List? ?? const []) {
        for (final cell in row as List) {
          cell is String ? add(cell) : walk(cell, overlay);
        }
      }
    }
    walk(node['c'], overlay);
    if (type == 'dialog') {
      add(node['action']);
      final cancel = node['cancel'] ?? 'Cancel';
      if (cancel != '') add(cancel);
    }
  }

  for (final part in ['top', 'body', 'bottom']) {
    walk(spec[part]);
  }
  for (final o in spec['overlay'] as List? ?? const []) {
    if (o is Map) walk(o['node'], true);
  }
  return FrameDigest(
    texts: texts,
    overlayTexts: overlayTexts,
    icons: icons,
    repeats: repeats,
  );
}
