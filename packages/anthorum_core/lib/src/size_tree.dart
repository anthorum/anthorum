// A tree of sizes, whatever is measured: a folder on disk in bytes, or the
// code of a repository in lines. The disk space checker and the dead-code
// check both fill it, and one view draws it.

/// A folder, file or piece of code with its [size], its children's included.
class SizeNode {
  const SizeNode(
    this.name,
    this.kind,
    this.size, {
    this.flag,
    this.why,
    this.children = const [],
  });

  final String name;

  /// `folder`, `file`, `code` (a declaration in a file) or `rest` (what
  /// [trimmed] summed up).
  final String kind;
  final int size;

  /// What to highlight it as: `trash`, `cache`, `build` or `duplicate` on a
  /// disk, `unused` or `testOnly` in code. Null: nothing special.
  final String? flag;

  /// The reason for [flag], or why it may still be needed, in a few words.
  final String? why;
  final List<SizeNode> children;

  /// This node with the [keep] largest children at each level, the others
  /// summed in one `rest` node. A child that is flagged, or has something
  /// flagged below it, always stays.
  SizeNode trimmed(int keep) {
    if (children.isEmpty) return this;
    final sorted = [...children]..sort(_largestFirst);
    final kept = <SizeNode>[];
    var restSize = 0, restCount = 0;
    for (final child in sorted) {
      if (kept.length < keep || child._hasFlag) {
        kept.add(child.trimmed(keep));
      } else {
        restSize += child.size;
        restCount++;
      }
    }
    if (restCount > 0) kept.add(SizeNode('$restCount more', 'rest', restSize));
    return SizeNode(name, kind, size, flag: flag, why: why, children: kept);
  }

  bool get _hasFlag => flag != null || children.any((c) => c._hasFlag);

  Map<String, Object> toJson() => {
    'name': name,
    'kind': kind,
    'size': size,
    'flag': ?flag,
    'why': ?why,
    if (children.isNotEmpty) 'children': [for (final c in children) c.toJson()],
  };

  factory SizeNode.fromJson(Map<String, dynamic> json) => SizeNode(
    json['name'] as String,
    json['kind'] as String,
    json['size'] as int,
    flag: json['flag'] as String?,
    why: json['why'] as String?,
    children: [
      for (final c in json['children'] as List? ?? const [])
        SizeNode.fromJson(c as Map<String, dynamic>),
    ],
  );
}

int _largestFirst(SizeNode a, SizeNode b) =>
    a.size != b.size ? b.size.compareTo(a.size) : a.name.compareTo(b.name);

/// A [root] with what it measures: [unit] is `bytes` or `lines`.
class SizeTree {
  const SizeTree(this.title, this.unit, this.root);

  final String title, unit;
  final SizeNode root;

  /// The flagged nodes with their path below the root, largest first. What is
  /// inside a flagged node is not listed again, so the sizes add up.
  List<({String path, SizeNode node})> get flagged {
    final out = <({String path, SizeNode node})>[];
    void walk(SizeNode node, String path) {
      if (node.flag != null) {
        out.add((path: path, node: node));
        return;
      }
      for (final c in node.children) {
        walk(c, path.isEmpty ? c.name : '$path/${c.name}');
      }
    }

    walk(root, '');
    return out..sort((a, b) {
      final bySize = b.node.size.compareTo(a.node.size);
      return bySize != 0 ? bySize : a.path.compareTo(b.path);
    });
  }

  Map<String, Object> toJson() => {
    'format': 'size-tree@1',
    'title': title,
    'unit': unit,
    'root': root.toJson(),
  };

  factory SizeTree.fromJson(Map<String, dynamic> json) {
    if (json['format'] != 'size-tree@1') {
      throw const FormatException('Not a size tree');
    }
    return SizeTree(
      json['title'] as String,
      json['unit'] as String,
      SizeNode.fromJson(json['root'] as Map<String, dynamic>),
    );
  }
}
