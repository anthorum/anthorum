import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/widgets/links_panel.dart';
import 'package:anthorum_core/anthorum_core.dart' show LinkStatus;

const _links = ['Berta', 'Carl', 'Dora', 'Emil'];
const _statuses = {
  'Berta': LinkStatus.machine,
  'Carl': LinkStatus.user,
  'Dora': LinkStatus.outdated,
  'Emil': LinkStatus.source,
};

Future<void> _pumpPanel(
  WidgetTester tester, {
  LinkStatus? Function(String)? statusOf,
  ValueChanged<String>? onUndoLink,
  required ValueChanged<String> onOpenLink,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LinksPanel(
          current: 'Current',
          outgoing: _links,
          backlinks: const [],
          fileRefs: const [],
          index: null,
          resolveLink: (link) => LinkResolution(
            target: link,
            status: LinkResolutionStatus.resolved,
            path: '$link.typ',
          ),
          onOpenLink: onOpenLink,
          onOpenPath: (_) {},
          onOpenFile: (_) {},
          onEditMetadata: () {},
          statusOf: statusOf,
          onUndoLink: onUndoLink,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('outgoing links show badges and Undo only for machine links', (
    tester,
  ) async {
    final opened = <String>[];
    final undone = <String>[];
    await _pumpPanel(
      tester,
      statusOf: (link) => _statuses[link],
      onUndoLink: undone.add,
      onOpenLink: opened.add,
    );
    expect(tester.takeException(), isNull);

    for (final entry in {
      'Berta': 'Auto',
      'Carl': 'You',
      'Dora': 'Outdated',
    }.entries) {
      final badge = find.byKey(Key('link-badge-${entry.key}'));
      expect(badge, findsOneWidget);
      final label = find.descendant(
        of: badge,
        matching: find.text(entry.value),
        matchRoot: true,
      );
      expect(label, findsOneWidget);
      expect(
        tester.widget<Text>(label).style?.fontSize,
        Theme.of(tester.element(label)).textTheme.labelSmall?.fontSize,
      );
    }
    expect(find.byKey(const Key('link-badge-Emil')), findsNothing);

    final undo = find.byKey(const Key('link-undo-Berta'));
    expect(undo, findsOneWidget);
    expect(find.byTooltip('Undo link'), findsOneWidget);
    expect(tester.getSize(undo).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(undo).height, greaterThanOrEqualTo(48));
    for (final link in ['Carl', 'Dora', 'Emil']) {
      expect(find.byKey(Key('link-undo-$link')), findsNothing);
    }
    await tester.tap(undo);
    await tester.pump();
    expect(undone, ['Berta']);
    expect(opened, isEmpty);

    await tester.tap(find.text('Berta'));
    await tester.pump();
    expect(opened, ['Berta']);
    expect(undone, ['Berta']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('default status shows no badges or Undo', (tester) async {
    await _pumpPanel(tester, onUndoLink: (_) {}, onOpenLink: (_) {});
    for (final link in _links) {
      expect(find.byKey(Key('link-badge-$link')), findsNothing);
      expect(find.byKey(Key('link-undo-$link')), findsNothing);
    }
    expect(find.byTooltip('Undo link'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('machine link has no Undo without a callback', (tester) async {
    await _pumpPanel(
      tester,
      statusOf: (link) => _statuses[link],
      onOpenLink: (_) {},
    );
    expect(find.byKey(const Key('link-badge-Berta')), findsOneWidget);
    expect(find.byKey(const Key('link-undo-Berta')), findsNothing);
    expect(find.byTooltip('Undo link'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
