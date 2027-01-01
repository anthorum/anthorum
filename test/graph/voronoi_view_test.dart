import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/graph.dart' show colorForSlot;
import 'package:anthorum/voronoi_view.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/settle.dart';

NoteRef _note(String path, List<String> tags) => NoteRef(
  id: path,
  path: path,
  title: path,
  outgoingLinks: const [],
  tags: tags,
);

// compute uses real isolates: each wait names what their result must show.
bool _laidOut() => find.byKey(const Key('voronoi-fit')).evaluate().isNotEmpty;

/// Labels of the whole semantics tree (needs `ensureSemantics`).
List<String> _labels(WidgetTester tester) {
  final labels = <String>[];
  void visit(SemanticsNode node) {
    labels.add(node.getSemanticsData().label);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  // ignore: deprecated_member_use
  visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
  return labels;
}

void main() {
  test('a page name keeps clear of the topic name over its cell', () {
    const cell = [
      Offset.zero,
      Offset(100, 0),
      Offset(100, 100),
      Offset(0, 100),
    ];
    const size = Size(40, 10);
    const at = Offset(30, 45);
    expect(clearOfNames(at, size, cell, const []), at);
    const name = Rect.fromLTRB(20, 40, 90, 60);
    final moved = clearOfNames(at, size, cell, const [name])!;
    expect((moved & size).overlaps(name), isFalse);
    expect(moved, const Offset(30, 30));
    // No room left in the cell: the name waits for a closer look.
    expect(
      clearOfNames(at, size, cell, const [Rect.fromLTRB(0, 5, 100, 95)]),
      isNull,
    );
  });

  test('a label never breaks inside a word', () {
    TextPainter label() => TextPainter(
      text: const TextSpan(
        text: 'Uncategorized',
        style: TextStyle(fontSize: 20),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    );
    final wide = label()..layout();
    int lines(TextPainter tp) => tp.computeLineMetrics().length;

    final little = label();
    expect(layoutWholeWords(little, wide.width * 0.9), isTrue);
    expect(lines(little), 1);
    expect(little.width, lessThanOrEqualTo(wide.width * 0.9));
    expect(layoutWholeWords(label(), wide.width * 0.4), isFalse);
    final room = label();
    expect(layoutWholeWords(room, wide.width * 2), isTrue);
    expect(room.width, wide.width);
  });

  final index = VaultIndex(
    notesByPath: {
      for (final n in [
        _note('n1', ['a1', 'a2']),
        _note('n2', ['a1', 'a2']),
        _note('n3', ['a1', 'a2']),
        _note('n4', ['b1', 'b2']),
        _note('n5', ['b1', 'b2']),
        _note('n6', ['b1', 'b2']),
        _note('n7', ['solo']),
      ])
        n.path: n,
    },
    backlinksByTarget: const {},
  );
  final communities = computeCommunities(index, minNotes: 2, minCoOccur: 2);

  Widget host({
    CommunityMap? c,
    ValueChanged<String>? onOpen,
    ValueChanged<String?>? onSelectionChanged,
    int revision = 1,
    Future<VoronoiResult> Function(VoronoiRequest)? computeLayout,
  }) => MaterialApp(
    home: Scaffold(
      body: VoronoiView(
        index: index,
        communities: c,
        indexRevision: revision,
        onOpenPath: onOpen ?? (_) {},
        onSelectionChanged: onSelectionChanged,
        computeLayout: computeLayout,
      ),
    ),
  );

  // The painter class is private; its fields are read dynamically.
  dynamic painter(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.painter)
      .firstWhere((p) => p.runtimeType.toString() == '_VoronoiPainter');

  // The roots are laid out and every level below them has come back.
  bool revealed(WidgetTester tester) =>
      _laidOut() &&
      (painter(tester).cells as List).every(
        (c) => (c.children as List).isEmpty || c.ready as bool,
      );

  // The clock step makes the frame that draws what has just arrived.
  Future<void> waitRevealed(WidgetTester tester) => settleUntil(
    tester,
    () => revealed(tester),
    pump: const Duration(milliseconds: 1),
  );

  testWidgets('selecting a cell repaints the highlight', (tester) async {
    await tester.pumpWidget(host(c: communities));
    await waitRevealed(tester);
    final before = painter(tester);
    await tester.tapAt(tester.getCenter(find.byType(VoronoiView)));
    await tester.pump();
    final after = painter(tester);
    expect(after.selectedPath, isNotNull);
    expect(after.shouldRepaint(before), isTrue);
  });

  testWidgets('hues are spread over the communities only', (tester) async {
    await tester.pumpWidget(host(c: communities));
    await settleUntil(tester, _laidOut);
    // Two communities plus Uncategorized: the force graph divides by two.
    expect(painter(tester).rootCount, communities.clusterOrder.length);
  });

  test('a cell outside every community is grey', () {
    const scheme = ColorScheme.light();
    final grey = colorForSlot(kVoronoiNoSlot, 2, scheme);
    expect(HSVColor.fromColor(grey).saturation, 0);
    expect(HSVColor.fromColor(colorForSlot(0, 2, scheme)).saturation, isNot(0));
  });

  test('territory cell fill lerps by depth and sibling parity', () {
    const scheme = ColorScheme.light();
    const base = Colors.blue;
    expect(
      territoryCellFill(
        base: base,
        depth: 0,
        oddSibling: false,
        scheme: scheme,
      ),
      Color.lerp(base, scheme.surface, 0.35),
    );
    expect(
      territoryCellFill(base: base, depth: 1, oddSibling: true, scheme: scheme),
      Color.lerp(base, scheme.surface, 0.35 + 0.25),
    );
    expect(
      territoryCellFill(
        base: base,
        depth: 4,
        oddSibling: false,
        scheme: scheme,
      ),
      Color.lerp(base, scheme.surface, 0.95),
    );
  });

  test('VoronoiView defaults lens fills to an empty map', () {
    final view = VoronoiView(
      index: index,
      communities: communities,
      indexRevision: 1,
      onOpenPath: (_) {},
    );
    expect(view.lensFills, isEmpty);
  });

  testWidgets('a failed layout stops and offers Retry', (tester) async {
    var calls = 0;
    var fail = true;
    Future<VoronoiResult> layout(VoronoiRequest req) {
      calls++;
      return fail
          ? Future.error(StateError('boom'))
          : Future.value(computeVoronoiTreemap(req));
    }

    await tester.pumpWidget(host(c: communities, computeLayout: layout));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(tester.takeException(), isStateError);
    expect(calls, 1, reason: 'must not respawn the layout on every build');
    expect(find.byKey(const Key('voronoi-retry')), findsOneWidget);

    fail = false;
    await tester.tap(find.byKey(const Key('voronoi-retry')));
    await tester.pump();
    await tester.pump();
    expect(calls, 2);
    expect(find.byKey(const Key('voronoi-fit')), findsOneWidget);
  });

  testWidgets('an index refresh keeps the zoom', (tester) async {
    await tester.pumpWidget(host(c: communities));
    await settleUntil(tester, _laidOut);
    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    controller.value = Matrix4.identity()..scaleByDouble(2, 2, 2, 1);
    await tester.pumpWidget(host(c: communities, revision: 2));
    await settleUntil(tester, _laidOut);
    expect(
      tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .getMaxScaleOnAxis(),
      2,
    );
  });

  testWidgets('"In group" names the cluster, not the tag', (tester) async {
    // x1 leads the community; m6 carries only x2, so its parent cell is the
    // tag x2 while its cluster is x1.
    final mixed = VaultIndex(
      notesByPath: {
        for (final n in [
          _note('m1', ['x1', 'x2']),
          _note('m2', ['x1', 'x2']),
          _note('m3', ['x1', 'x2']),
          _note('m4', ['x1']),
          _note('m5', ['x1']),
          _note('m6', ['x2']),
        ])
          n.path: n,
      },
      backlinksByTarget: const {},
    );
    final c = computeCommunities(mixed, minNotes: 2, minCoOccur: 2);
    final cluster = c.noteToCluster['m6']!;
    expect(cluster, isNot('x2'), reason: 'fixture: tag differs from cluster');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoronoiView(
            index: mixed,
            communities: c,
            indexRevision: 1,
            onOpenPath: (_) {},
            initialSelectedPath: 'm6',
            clusterNames: {cluster: 'Renamed cluster'},
          ),
        ),
      ),
    );
    await settleUntil(
      tester,
      () => find.text('In group Renamed cluster').evaluate().isNotEmpty,
    );
    expect(find.text('In group Renamed cluster'), findsOneWidget);
  });

  testWidgets('renders and a tap selects before Open opens a note', (
    tester,
  ) async {
    // At the 800x600 test viewport every cell of this tiny fixture is already
    // past the reveal threshold, so a tap lands on a leaf note cell.
    final opened = <String>[];
    await tester.pumpWidget(host(c: communities, onOpen: opened.add));
    await waitRevealed(tester);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(find.byKey(const Key('voronoi-fit')), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.byType(VoronoiView)));
    await tester.pump();
    expect(opened, isEmpty);
    expect(find.byKey(const Key('voronoi-open')), findsOneWidget);
    await tester.tap(find.byKey(const Key('voronoi-open')));
    await tester.pump();
    expect(opened, hasLength(1));
    expect(index.notesByPath.keys, contains(opened.single));
  });

  testWidgets('reports Voronoi selection changes', (tester) async {
    final selected = <String?>[];
    await tester.pumpWidget(
      host(c: communities, onSelectionChanged: selected.add),
    );
    await waitRevealed(tester);
    await tester.tapAt(tester.getCenter(find.byType(VoronoiView)));
    await tester.pump();
    expect(selected, hasLength(1));
    expect(selected.single, isNotNull);
  });

  testWidgets('exposes visible cells as semantics nodes', (tester) async {
    // The CustomPainterSemantics nodes _VoronoiPainter emits are synthetic
    // children of the CustomPaint's own SemanticsNode — they aren't backed
    // by their own Element/RenderObject, so `find.bySemanticsLabel` (which
    // matches on an Element's own attached SemanticsNode) can't see them.
    // Walk the raw semantics tree instead, which is the same thing a screen
    // reader would traverse.
    final handle = tester.ensureSemantics();
    final opened = <String>[];
    await tester.pumpWidget(host(c: communities, onOpen: opened.add));
    await waitRevealed(tester);

    // ignore: deprecated_member_use — rootPipelineOwner has no semanticsOwner
    final owner = tester.binding.pipelineOwner.semanticsOwner!;
    final byLabel = <String, SemanticsNode>{};
    void visit(SemanticsNode node) {
      final label = node.getSemanticsData().label;
      if (label.isNotEmpty) byLabel[label] = node;
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(owner.rootSemanticsNode!);

    // At the 800x600 test viewport every cell of this fixture is already
    // past the reveal threshold (see the tap test above), so the visible
    // cells are leaf note cells labeled with their paths.
    for (final path in index.notesByPath.keys) {
      expect(byLabel, contains(path));
    }
    // Open clusters still name themselves (their names vanished at normal
    // zoom once their tags were shown).
    expect(byLabel.keys.where((label) => label.endsWith(' group')), isNotEmpty);

    // Activating a leaf's semantics node does exactly what tapping it does:
    // select it, then Open in the shared bar opens the note.
    owner.performAction(byLabel['n1']!.id, SemanticsAction.tap);
    await tester.pump();
    expect(opened, isEmpty);
    await tester.tap(find.byKey(const Key('voronoi-open')));
    await tester.pump();
    expect(opened, ['n1']);

    handle.dispose();
  });

  testWidgets(
    'overflow activation opens omitted notes and cached levels survive zoom',
    (tester) async {
      final handle = tester.ensureSemantics();
      final large = VaultIndex(
        notesByPath: {
          for (var i = 0; i < 151; i++) 'note$i': _note('note$i', []),
        },
        backlinksByTarget: const {},
      );
      final groups = computeCommunities(large);
      final opened = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoronoiView(
              index: large,
              communities: groups,
              indexRevision: 1,
              onOpenPath: (_) {},
              onOpenNotes: opened.add,
            ),
          ),
        ),
      );
      await settleUntil(tester, () => _labels(tester).contains('+2 more'));
      // The initial community is revealed at this viewport, so its overflow
      // becomes an accessible leaf after the child isolate completes.
      // ignore: deprecated_member_use
      final owner = tester.binding.pipelineOwner.semanticsOwner!;
      SemanticsNode? overflow;
      void visit(SemanticsNode node) {
        if (node.getSemanticsData().label == '+2 more') overflow = node;
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(owner.rootSemanticsNode!);
      expect(overflow, isNotNull);
      owner.performAction(overflow!.id, SemanticsAction.tap);
      expect(opened.single.length, 2);
      expect(opened.single.toSet().length, 2);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      final controller = viewer.transformationController!;
      controller.value = Matrix4.identity()..scaleByDouble(0.5, 0.5, 0.5, 1);
      await tester.pump();
      controller.value = Matrix4.identity();
      await tester.pump();
      overflow = null;
      visit(owner.rootSemanticsNode!);
      expect(overflow, isNotNull);
      handle.dispose();
    },
  );

  testWidgets('unrevealed group loads only after crossing the zoom threshold', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final small = VaultIndex(
      notesByPath: {'leaf': _note('leaf', [])},
      backlinksByTarget: const {},
    );
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 100,
            height: 100,
            child: VoronoiView(
              index: small,
              communities: computeCommunities(small),
              indexRevision: 1,
              onOpenPath: opened.add,
            ),
          ),
        ),
      ),
    );
    await settleUntil(
      tester,
      () => _labels(tester).contains('Uncategorized, 1 pages'),
    );
    // 'leaf' must stay hidden: there is no state to wait for.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    // ignore: deprecated_member_use
    final owner = tester.binding.pipelineOwner.semanticsOwner!;
    final labels = <String>[];
    void visit(SemanticsNode node) {
      labels.add(node.getSemanticsData().label);
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(owner.rootSemanticsNode!);
    expect(labels, contains('Uncategorized, 1 pages'));
    expect(labels, isNot(contains('leaf')));
    await tester.tapAt(tester.getCenter(find.byType(VoronoiView)));
    expect(opened, isEmpty);
    await tester.pumpAndSettle();
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    viewer.transformationController!.value = Matrix4.identity()
      ..scaleByDouble(2, 2, 2, 1);
    await settleUntil(tester, () => _labels(tester).contains('leaf'));
    labels.clear();
    visit(owner.rootSemanticsNode!);
    expect(labels, contains('leaf'));
    handle.dispose();
  });

  testWidgets('shows a placeholder while communities are missing', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    expect(find.text('Finding groups…'), findsOneWidget);
  });

  group('lens fills', () {
    Future<dynamic> pumpFills(
      WidgetTester tester,
      Map<String, Color> Function(ColorScheme) fills,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: VoronoiView(
                index: index,
                communities: communities,
                indexRevision: 1,
                onOpenPath: (_) {},
                lensFills: fills(Theme.of(context).colorScheme),
              ),
            ),
          ),
        ),
      );
      await waitRevealed(tester);
      return painter(tester);
    }

    String rootLabel(dynamic p, dynamic cell) {
      var c = cell;
      while (c.depth != 0) {
        c = p.cells[c.parent];
      }
      return c.label as String;
    }

    testWidgets('an override colours its root cell and its descendants', (
      tester,
    ) async {
      final p = await pumpFills(tester, (s) => {'__none__': s.tertiary});
      final label = rootLabel(p, p.cells[p.roots.first]);
      final scheme = p.colorScheme as ColorScheme;
      final p2 = await pumpFills(tester, (s) => {label: s.tertiary});
      for (final cell in p2.cells) {
        final expected = rootLabel(p2, cell) == label
            ? scheme.tertiary
            : colorForSlot(cell.colorSlot as int, p2.rootCount as int, scheme);
        for (final sibling in [0, 1]) {
          expect(
            p2.fillFor(cell, sibling),
            territoryCellFill(
              base: expected,
              depth: cell.depth as int,
              oddSibling: sibling.isOdd,
              scheme: scheme,
            ),
          );
        }
      }
      expect(
        p2.cells.any((c) => c.depth > 0 && rootLabel(p2, c) == label),
        isTrue,
        reason: 'fixture: the overridden root has descendants',
      );
    });

    testWidgets('without lens fills every cell keeps its slot colour', (
      tester,
    ) async {
      final p = await pumpFills(tester, (_) => const {});
      final scheme = p.colorScheme as ColorScheme;
      for (final cell in p.cells) {
        expect(
          p.fillFor(cell, 0),
          territoryCellFill(
            base: colorForSlot(
              cell.colorSlot as int,
              p.rootCount as int,
              scheme,
            ),
            depth: cell.depth as int,
            oddSibling: false,
            scheme: scheme,
          ),
        );
      }
    });
  });
}
