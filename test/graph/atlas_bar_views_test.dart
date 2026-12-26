import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_ui/ds/constants.dart';

void main() {
  late AtlasView work;
  late AtlasView reading;

  setUp(() {
    work = const AtlasView(
      name: 'Work',
      state: AtlasState(map: 'local'),
    );
    reading = const AtlasView(
      name: 'Reading',
      state: AtlasState(map: 'allFiles'),
    );
  });

  Future<void> pumpBar(
    WidgetTester tester, {
    List<AtlasView>? views,
    ValueChanged<String>? onSaveView,
    ValueChanged<AtlasView>? onApplyView,
    ValueChanged<AtlasView>? onDeleteView,
    ValueChanged<String>? onExport,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AtlasBar(
            atlas: const AtlasState(),
            onChanged: (_) {},
            kinds: const {},
            origins: const {},
            views: views,
            onSaveView: onSaveView,
            onApplyView: onApplyView,
            onDeleteView: onDeleteView,
            onExport: onExport,
          ),
        ),
      ),
    );
  }

  Future<void> openViews(WidgetTester tester) async {
    final button = find.byTooltip('Views');
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('views are off when omitted', (tester) async {
    await pumpBar(tester);
    expect(find.byTooltip('Views'), findsNothing);
  });

  testWidgets('Export is in the views menu when the screen can export', (
    tester,
  ) async {
    final exported = <String>[];
    await pumpBar(tester, views: const [], onExport: exported.add);
    await openViews(tester);
    await tester.tap(find.text('Export as GraphML'));
    await tester.pumpAndSettle();
    expect(exported, ['graphml']);
  });

  testWidgets('empty views menu offers only save', (tester) async {
    await pumpBar(tester, views: const []);
    await openViews(tester);
    expect(find.text('Save current view…'), findsOneWidget);
    expect(find.textContaining('Export'), findsNothing);
    expect(find.text('Work'), findsNothing);
    expect(find.text('Reading'), findsNothing);
  });

  testWidgets('menu lists saved views and applies a selection', (tester) async {
    AtlasView? applied;
    await pumpBar(
      tester,
      views: [work, reading],
      onApplyView: (view) => applied = view,
    );
    await openViews(tester);
    expect(find.text('Work').first, findsOneWidget);
    expect(find.text('Reading'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Work').first).dy,
      lessThan(tester.getTopLeft(find.text('Save current view…')).dy),
    );
    await tester.tap(find.text('Work').first);
    await tester.pumpAndSettle();
    expect(applied, same(work));
    expect(find.text('Save current view…'), findsNothing);
  });

  testWidgets('save dialog validates and trims the name; cancel is inert', (
    tester,
  ) async {
    final saved = <String>[];
    await pumpBar(tester, views: const [], onSaveView: saved.add);
    await openViews(tester);
    await tester.tap(find.text('Save current view…'));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('atlas-view-name'));
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).decoration!.border, kFieldBorder);
    final save = find.widgetWithText(FilledButton, 'Save');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(field, '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(field, '  Lab  ');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved, ['Lab']);
    expect(find.byKey(const Key('atlas-view-name')), findsNothing);

    await openViews(tester);
    await tester.tap(find.text('Save current view…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('atlas-view-name')), 'Ignore');
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(saved, ['Lab']);
  });

  testWidgets('delete controls call delete without applying', (tester) async {
    AtlasView? deleted;
    var applied = false;
    await pumpBar(
      tester,
      views: [work, reading],
      onApplyView: (_) => applied = true,
      onDeleteView: (view) => deleted = view,
    );
    await openViews(tester);
    final target = find.byTooltip('Delete view Work');
    expect(target, findsOneWidget);
    expect(find.byTooltip('Delete view Reading'), findsOneWidget);
    final button = find.ancestor(of: target, matching: find.byType(IconButton));
    expect(tester.getSize(button).width, greaterThanOrEqualTo(kMinTapTarget));
    expect(tester.getSize(button).height, greaterThanOrEqualTo(kMinTapTarget));
    await tester.tap(button);
    expect(deleted, same(work));
    expect(applied, isFalse);
  });

  testWidgets('long saved view names do not overflow at 360 dp', (
    tester,
  ) async {
    final longName = 'A very long saved view name ${'with many words ' * 8}';
    await pumpBar(
      tester,
      views: [AtlasView(name: longName, state: const AtlasState())],
    );
    await openViews(tester);
    expect(tester.takeException(), isNull);
  });
}
