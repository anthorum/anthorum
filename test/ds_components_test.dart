import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum/widgets/ds/ds.dart';

Widget _app(Widget body) => MaterialApp(
  theme: anthorumTheme(Brightness.light),
  home: Scaffold(body: body),
);

Future<void> _pumpPropertyField(
  WidgetTester tester, {
  required TableColumn column,
  required String value,
  ValueChanged<String>? onChanged,
  bool readOnly = false,
  String? lockedReason,
  bool interactive = true,
}) async {
  await tester.pumpWidget(
    _app(
      PropertyField(
        column: column,
        value: value,
        onChanged: onChanged,
        readOnly: readOnly,
        lockedReason: lockedReason,
        interactive: interactive,
      ),
    ),
  );
}

void main() {
  group('PageHeader', () {
    Future<void> pumpHeader(WidgetTester tester, PageHeader header) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Scaffold(appBar: header),
        ),
      );
    }

    testWidgets('shows a title inside one AppBar', (tester) async {
      await pumpHeader(tester, const PageHeader(title: 'Library'));
      expect(find.text('Library'), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
    });

    testWidgets('appends a count to the title', (tester) async {
      await pumpHeader(tester, const PageHeader(title: 'Library', count: 12));
      expect(find.text('Library · 12'), findsOneWidget);
    });

    testWidgets('uses titleWidget and places its icon before the title', (
      tester,
    ) async {
      await pumpHeader(
        tester,
        const PageHeader(titleWidget: Text('Tue, 1 Dec')),
      );
      expect(find.text('Tue, 1 Dec'), findsOneWidget);
      expect(find.text('Ignored'), findsNothing);

      await pumpHeader(
        tester,
        const PageHeader(title: 'Library', icon: Icons.folder),
      );
      expect(find.byIcon(Icons.folder), findsOneWidget);
      expect(
        tester.getCenter(find.byIcon(Icons.folder)).dx,
        lessThan(tester.getCenter(find.text('Library')).dx),
      );
    });

    testWidgets('search and more buttons call back and meet the tap target', (
      tester,
    ) async {
      var searches = 0;
      var mores = 0;
      await pumpHeader(
        tester,
        PageHeader(
          title: 'T',
          onSearch: () => searches++,
          onMore: () => mores++,
        ),
      );
      final search = find.byKey(const ValueKey('page-header-search'));
      final more = find.byKey(const ValueKey('page-header-more'));
      expect(search, findsOneWidget);
      expect(more, findsOneWidget);
      for (final button in [search, more]) {
        expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      }
      await tester.tap(search);
      await tester.tap(more);
      expect(searches, 1);
      expect(mores, 1);

      await pumpHeader(tester, const PageHeader(title: 'T'));
      expect(find.byKey(const ValueKey('page-header-search')), findsNothing);
      expect(find.byKey(const ValueKey('page-header-more')), findsNothing);
    });

    testWidgets('places actions before search and more', (tester) async {
      await pumpHeader(
        tester,
        PageHeader(
          title: 'T',
          actions: const [
            SizedBox(key: ValueKey('action-one'), width: 10, height: 10),
            SizedBox(key: ValueKey('action-two'), width: 10, height: 10),
          ],
          onSearch: () {},
          onMore: () {},
        ),
      );
      final xs = [
        'action-one',
        'action-two',
        'page-header-search',
        'page-header-more',
      ].map((key) => tester.getCenter(find.byKey(ValueKey(key))).dx).toList();
      for (var index = 1; index < xs.length; index++) {
        expect(xs[index - 1], lessThan(xs[index]));
      }
    });

    testWidgets('shows the appropriate search icon for each state', (
      tester,
    ) async {
      await pumpHeader(
        tester,
        PageHeader(title: 'T', onSearch: () {}, searchActive: false),
      );
      expect(find.byIcon(Icons.search), findsOneWidget);
      await pumpHeader(
        tester,
        PageHeader(title: 'T', onSearch: () {}, searchActive: true),
      );
      expect(find.byIcon(Icons.close), findsOneWidget);
    });

    testWidgets('uses regular and compact toolbar heights', (tester) async {
      for (final (compact, height) in [(false, 56.0), (true, 48.0)]) {
        final header = PageHeader(title: 'T', compact: compact);
        await pumpHeader(tester, header);
        expect(
          tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight,
          height,
        );
        expect(header.preferredSize.height, height);
      }
    });

    testWidgets('passes leading through and disables implied leading', (
      tester,
    ) async {
      await pumpHeader(
        tester,
        const PageHeader(
          title: 'T',
          leading: SizedBox(key: Key('lead')),
        ),
      );
      expect(find.byKey(const Key('lead')), findsOneWidget);
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).automaticallyImplyLeading,
        isFalse,
      );
    });
  });

  group('fieldTypeIcon', () {
    test('maps column types to their icons', () {
      expect(fieldTypeIcon(ColumnType.text), Icons.short_text);
      expect(fieldTypeIcon(ColumnType.number), Icons.tag);
      expect(fieldTypeIcon(ColumnType.date), Icons.event);
      expect(fieldTypeIcon(ColumnType.checkbox), Icons.check_box);
      expect(fieldTypeIcon(ColumnType.select), Icons.arrow_drop_down_circle);
      expect(fieldTypeIcon(ColumnType.multiSelect), Icons.checklist);
      expect(fieldTypeIcon(ColumnType.entity), AppIcons.link);
      expect(fieldTypeIcon(ColumnType.relation), AppIcons.link);
      expect(fieldTypeIcon(ColumnType.url), Icons.language);
      expect(fieldTypeIcon(ColumnType.email), Icons.mail);
    });

    test('locked columns use the lock icon', () {
      for (final type in ColumnType.values) {
        expect(fieldTypeIcon(type, locked: true), Icons.lock);
      }
    });
  });

  group('PropertyPill', () {
    testWidgets('shows its label once and uses tone colors and radius', (
      tester,
    ) async {
      for (final entry in <(PropertyPillTone, Color, Color)>[
        (
          PropertyPillTone.neutral,
          anthorumTheme(Brightness.light).colorScheme.surfaceContainerHighest,
          anthorumTheme(Brightness.light).colorScheme.onSurface,
        ),
        (
          PropertyPillTone.primary,
          anthorumTheme(Brightness.light).colorScheme.primaryContainer,
          anthorumTheme(Brightness.light).colorScheme.onPrimaryContainer,
        ),
        (
          PropertyPillTone.tertiary,
          anthorumTheme(Brightness.light).colorScheme.tertiaryContainer,
          anthorumTheme(Brightness.light).colorScheme.onTertiaryContainer,
        ),
      ]) {
        await tester.pumpWidget(
          _app(PropertyPill('Northwind Labs', tone: entry.$1)),
        );
        expect(find.text('Northwind Labs'), findsOneWidget);
        final decoration =
            tester.widget<DecoratedBox>(find.byType(DecoratedBox)).decoration
                as BoxDecoration;
        expect(decoration.color, entry.$2);
        expect(decoration.borderRadius, BorderRadius.circular(kRadiusSmall));
        expect(
          tester.widget<Text>(find.text('Northwind Labs')).style?.color,
          entry.$3,
        );
      }
    });

    testWidgets('only tappable pills have an InkWell and meet the target', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const PropertyPill('Northwind Labs')));
      expect(find.byType(InkWell), findsNothing);

      var taps = 0;
      await tester.pumpWidget(
        _app(PropertyPill('Northwind Labs', onTap: () => taps++)),
      );
      final hit = find.byKey(const Key('property-pill-hit'));
      expect(find.byType(InkWell), findsOneWidget);
      expect(tester.getSize(hit).height, greaterThanOrEqualTo(kMinTapTarget));
      expect(
        tester.getSize(find.byType(DecoratedBox)).height,
        lessThan(kMinTapTarget),
      );
      await tester.tap(hit);
      expect(taps, 1);
    });

    testWidgets('long labels ellipsize without layout exceptions', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const SizedBox(
            width: 100,
            child: PropertyPill('A very long organization name'),
          ),
        ),
      );
      final label = tester.widget<Text>(
        find.text('A very long organization name'),
      );
      expect(label.maxLines, 1);
      expect(label.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uses labelMedium and adapts neutral fill to dark theme', (
      tester,
    ) async {
      final light = anthorumTheme(Brightness.light);
      await tester.pumpWidget(_app(const PropertyPill('Light')));
      final text = tester.widget<Text>(find.text('Light'));
      // Compare with the themed style: the raw theme has no sizes until
      // `Theme.of` merges the typography.
      final themed = Theme.of(
        tester.element(find.text('Light')),
      ).textTheme.labelMedium!;
      expect(text.style?.fontSize, themed.fontSize);
      expect(text.style?.fontWeight, themed.fontWeight);
      expect(text.style?.color, light.textTheme.labelMedium?.color);
      final lightDecoration =
          tester.widget<DecoratedBox>(find.byType(DecoratedBox)).decoration
              as BoxDecoration;

      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.dark),
          home: const Scaffold(body: PropertyPill('Dark')),
        ),
      );
      // The theme change animates: settle before reading the dark colors.
      await tester.pumpAndSettle();
      final darkDecoration =
          tester.widget<DecoratedBox>(find.byType(DecoratedBox)).decoration
              as BoxDecoration;
      expect(darkDecoration.color, isNot(lightDecoration.color));
    });
  });

  group('PropertyField', () {
    testWidgets('read-only entity values keep the link icon and pill', (
      tester,
    ) async {
      await _pumpPropertyField(
        tester,
        column: const TableColumn('team', ColumnType.entity, readOnly: true),
        value: '[[Platform team]]',
        readOnly: true,
      );

      expect(find.byIcon(Icons.lock), findsNothing);
      expect(find.byIcon(AppIcons.link), findsOneWidget);
      expect(find.text('Platform team'), findsOneWidget);
      expect(find.byType(PropertyPill), findsOneWidget);
    });

    testWidgets('machine-owned text values show the lock icon', (tester) async {
      await _pumpPropertyField(
        tester,
        column: const TableColumn(
          'notes',
          ColumnType.text,
          readOnly: true,
          managed: true,
        ),
        value: 'Machine owned',
        readOnly: true,
      );

      expect(find.byIcon(Icons.lock), findsOneWidget);
      expect(find.text('Machine owned'), findsOneWidget);
    });

    testWidgets('read-only empty entity fields have no add placeholder', (
      tester,
    ) async {
      await _pumpPropertyField(
        tester,
        column: const TableColumn('team', ColumnType.entity, readOnly: true),
        value: '',
        readOnly: true,
      );

      expect(find.byKey(const Key('property-add')), findsNothing);
    });

    testWidgets('renders a labeled select row with a typed icon', (
      tester,
    ) async {
      await _pumpPropertyField(
        tester,
        column: TableColumn(
          'role',
          ColumnType.select,
          label: 'Role',
          options: ['Engineer', 'Designer'],
        ),
        value: 'Engineer',
      );
      expect(find.text('Role'), findsOneWidget);
      expect(find.byType(PropertyPill), findsOneWidget);
      expect(find.text('Engineer'), findsOneWidget);
      final icon = tester.widget<Icon>(
        find.byIcon(Icons.arrow_drop_down_circle),
      );
      expect(icon.size, kIconSmall);
      expect(
        tester.getSize(find.byType(PropertyField)).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
    });

    testWidgets('shows add only for an empty editable field', (tester) async {
      await _pumpPropertyField(
        tester,
        column: const TableColumn('name', ColumnType.text),
        value: '',
      );
      expect(find.byKey(const Key('property-add')), findsOneWidget);
      final add = tester.widget<Text>(find.byKey(const Key('property-add')));
      expect(
        add.style?.color,
        Theme.of(
          tester.element(find.byKey(const Key('property-add'))),
        ).colorScheme.onSurfaceVariant,
      );
      await _pumpPropertyField(
        tester,
        column: const TableColumn('name', ColumnType.text),
        value: '',
        readOnly: true,
      );
      expect(find.byKey(const Key('property-add')), findsNothing);
    });

    testWidgets('renders multi, entity, email and URL values appropriately', (
      tester,
    ) async {
      await _pumpPropertyField(
        tester,
        column: const TableColumn('tags', ColumnType.multiSelect),
        value: 'a, b',
      );
      expect(find.byType(PropertyPill), findsNWidgets(2));

      var changes = 0;
      await _pumpPropertyField(
        tester,
        column: const TableColumn('people', ColumnType.entity),
        // Link cells hold link text; plain text is one link (W56.T3).
        value: '[[a|Ana]], [[b|Bo]]',
        onChanged: (_) => changes++,
      );
      expect(find.byType(PropertyPill), findsNWidgets(2));
      await tester.tap(find.text('Ana'));
      expect(changes, 0);

      for (final (type, value) in <(ColumnType, String)>[
        (ColumnType.email, 'a@x.org'),
        (ColumnType.url, 'https://x.org'),
      ]) {
        await _pumpPropertyField(
          tester,
          column: TableColumn('contact', type),
          value: value,
        );
        final text = tester.widget<Text>(find.text(value));
        expect(
          text.style?.color,
          Theme.of(tester.element(find.text(value))).colorScheme.primary,
        );
      }
    });

    testWidgets('text edit submits changed text once and ignores unchanged', (
      tester,
    ) async {
      final changes = <String>[];
      await _pumpPropertyField(
        tester,
        column: const TableColumn('name', ColumnType.text),
        value: 'old',
        onChanged: changes.add,
      );
      await tester.tap(find.text('old'));
      await tester.pump();
      final field = find.byKey(const Key('property-edit'));
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.widget<TextField>(field).controller?.text, 'old');
      expect(tester.widget<TextField>(field).decoration?.border, kFieldBorder);
      await tester.enterText(field, 'new');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(changes, ['new']);

      await tester.tap(find.text('new'));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(changes, ['new']);
    });

    testWidgets('commits changed text on blur', (tester) async {
      final changes = <String>[];
      await _pumpPropertyField(
        tester,
        column: const TableColumn('name', ColumnType.text),
        value: 'old',
        onChanged: changes.add,
      );
      await tester.tap(find.text('old'));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('property-edit')), 'new');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(changes, ['new']);
    });

    testWidgets('uses number and email keyboards', (tester) async {
      for (final (type, value, keyboard)
          in <(ColumnType, String, TextInputType)>[
            (
              ColumnType.number,
              '12.5',
              const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
            ),
            (ColumnType.email, 'a@x.org', TextInputType.emailAddress),
          ]) {
        final changes = <String>[];
        await _pumpPropertyField(
          tester,
          column: TableColumn('value', type),
          value: value,
          onChanged: changes.add,
        );
        await tester.tap(find.text(value));
        await tester.pump();
        final field = tester.widget<TextField>(
          find.byKey(const Key('property-edit')),
        );
        expect(field.keyboardType, keyboard);
        await tester.enterText(find.byKey(const Key('property-edit')), 'new');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(changes, ['new']);
      }
    });

    testWidgets('checkbox values preserve their spelling', (tester) async {
      for (final (value, expected) in <(String, String)>[
        ('true', 'false'),
        ('yes', 'no'),
        ('', 'true'),
        ('No', 'Yes'),
      ]) {
        final changes = <String>[];
        await _pumpPropertyField(
          tester,
          column: const TableColumn('done', ColumnType.checkbox),
          value: value,
          onChanged: changes.add,
        );
        expect(tester.getSize(find.byType(Checkbox)).height, kMinTapTarget);
        await tester.tap(find.byType(Checkbox));
        expect(changes, [expected]);
      }
    });

    testWidgets('date picker commits selection and cancel does nothing', (
      tester,
    ) async {
      final changes = <String>[];
      await _pumpPropertyField(
        tester,
        column: const TableColumn('date', ColumnType.date),
        value: '2026-03-12',
        onChanged: changes.add,
      );
      await tester.tap(find.text('12 Mar 2026'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('20').last);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final picked = parseTableDate(changes.single);
      expect(picked, DateTime(2026, 3, 20));

      await tester.tap(find.text('20 Mar 2026'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(changes, hasLength(1));
    });

    testWidgets(
      'the select menu opens at the value, not over the names (T85)',
      (tester) async {
        await _pumpPropertyField(
          tester,
          column: TableColumn(
            'role',
            ColumnType.select,
            options: ['Engineer', 'Designer'],
          ),
          value: 'Engineer',
          onChanged: (_) {},
        );
        final valueLeft = tester.getTopLeft(find.byType(PropertyPill)).dx;
        await tester.tap(find.text('Engineer'));
        await tester.pumpAndSettle();
        final menuLeft = tester
            .getTopLeft(find.byType(PopupMenuItem<int>).first)
            .dx;
        expect(menuLeft, greaterThanOrEqualTo(valueLeft));
      },
    );

    testWidgets('select menus choose existing and new values', (tester) async {
      final changes = <String>[];
      await _pumpPropertyField(
        tester,
        column: TableColumn(
          'role',
          ColumnType.select,
          options: ['Engineer', 'Designer'],
        ),
        value: 'Engineer',
        onChanged: changes.add,
      );
      await tester.tap(find.text('Engineer'));
      await tester.pumpAndSettle();
      expect(find.text('Designer'), findsOneWidget);
      expect(find.text('New value…'), findsOneWidget);
      await tester.tap(find.text('Designer'));
      expect(changes, ['Designer']);

      await _pumpPropertyField(
        tester,
        column: TableColumn(
          'tags',
          ColumnType.multiSelect,
          options: ['a', 'b'],
        ),
        value: 'a',
        onChanged: changes.add,
      );
      await tester.tap(find.text('a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('b'));
      expect(changes.last, 'a, b');
      await tester.pumpAndSettle();

      await _pumpPropertyField(
        tester,
        column: TableColumn(
          'tags',
          ColumnType.multiSelect,
          options: ['a', 'b'],
        ),
        value: 'a, b',
        onChanged: changes.add,
      );
      await tester.tap(find.text('a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('a').last);
      expect(changes.last, 'b');

      await _pumpPropertyField(
        tester,
        column: const TableColumn('role', ColumnType.select),
        value: 'Engineer',
        onChanged: changes.add,
      );
      await tester.tap(find.text('Engineer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New value…'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).decoration?.border,
        kFieldBorder,
      );
      expect(find.text('Cancel').evaluate().length, 1);
      expect(find.text('Add').evaluate().length, 1);
      await tester.enterText(find.byType(TextField), 'Advisor');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(changes.last, 'Advisor');

      await _pumpPropertyField(
        tester,
        column: const TableColumn('tags', ColumnType.multiSelect),
        value: 'a',
        onChanged: changes.add,
      );
      await tester.tap(find.text('a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New value…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'c');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(changes.last, 'a, c');
    });

    testWidgets('locked rows show reason and ignore taps', (tester) async {
      final changes = <String>[];
      await _pumpPropertyField(
        tester,
        column: const TableColumn('role', ColumnType.select),
        value: 'Engineer',
        readOnly: true,
        lockedReason: 'Installed pack',
        onChanged: changes.add,
      );
      expect(find.byIcon(Icons.lock), findsOneWidget);
      expect(find.byTooltip('Installed pack'), findsOneWidget);
      await tester.tap(find.text('Engineer'));
      expect(changes, isEmpty);
    });

    testWidgets('noninteractive row lets its parent receive the tap', (
      tester,
    ) async {
      var parentTaps = 0;
      final changes = <String>[];
      await tester.pumpWidget(
        _app(
          InkWell(
            onTap: () => parentTaps++,
            child: PropertyField(
              column: const TableColumn('name', ColumnType.text),
              value: 'Ada',
              interactive: false,
              onChanged: changes.add,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ada'));
      expect(parentTaps, 1);
      expect(changes, isEmpty);
    });
  });

  group('AppTile', () {
    testWidgets('tappable tile calls onTap and meets the 48dp target', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(
          AppTile(
            icon: AppIcons.settings,
            title: 'Settings',
            subtitle: 'Appearance, sync',
            onTap: () => taps++,
          ),
        ),
      );
      await tester.tap(find.text('Settings'));
      expect(taps, 1);
      expect(
        tester.getSize(find.byType(ListTile)).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(tester.widget<Icon>(find.byType(Icon)).size, kIcon);
    });

    testWidgets('disabled tile ignores taps; info row has no handler', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(
          Column(
            children: [
              AppTile(
                icon: AppIcons.sync,
                title: 'Sync now',
                enabled: false,
                onTap: () => taps++,
              ),
              const AppTile(icon: AppIcons.folder, title: 'Local folder'),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Sync now'), warnIfMissed: false);
      await tester.tap(find.text('Local folder'), warnIfMissed: false);
      expect(taps, 0);
      final tiles = tester.widgetList<ListTile>(find.byType(ListTile)).toList();
      expect(tiles[0].enabled, isFalse);
      expect(tiles[1].onTap, isNull);
    });

    testWidgets('selected state reaches the ListTile', (tester) async {
      await tester.pumpWidget(
        _app(
          const AppTile(icon: AppIcons.folder, title: 'Vault', selected: true),
        ),
      );
      expect(tester.widget<ListTile>(find.byType(ListTile)).selected, isTrue);
    });

    testWidgets('single-line subtitle stays on one line', (tester) async {
      await tester.pumpWidget(
        _app(
          AppTile(
            icon: AppIcons.folder,
            title: 'Local folder',
            subtitle: 'very/long/path/' * 20,
            singleLineSubtitle: true,
          ),
        ),
      );
      final subtitle = tester.widget<Text>(
        find.textContaining('very/long/path/'),
      );
      expect(subtitle.maxLines, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('flat mode keeps one edge-to-edge ListTile', (tester) async {
      await tester.pumpWidget(
        _app(
          const AppTile(icon: AppIcons.folder, title: 'Knowledge', flat: true),
        ),
      );
      expect(find.byType(ListTile), findsOneWidget);
      final tile = tester.widget<ListTile>(find.byType(ListTile));
      expect(
        tile.contentPadding,
        const EdgeInsets.symmetric(horizontal: kSpace16),
      );
      expect(tile.shape, isNull);
    });

    testWidgets('count and chevron are defaults overridden by trailing', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const AppTile(
            icon: AppIcons.folder,
            title: 'Counted',
            count: 89,
            chevron: true,
          ),
        ),
      );
      expect(find.text('89'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      await tester.pumpWidget(
        _app(
          const AppTile(icon: AppIcons.folder, title: 'Chevron', chevron: true),
        ),
      );
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      expect(find.text('89'), findsNothing);

      await tester.pumpWidget(
        _app(
          const AppTile(
            icon: AppIcons.folder,
            title: 'Explicit',
            count: 89,
            chevron: true,
            trailing: Icon(Icons.star),
          ),
        ),
      );
      expect(find.byIcon(Icons.star), findsOneWidget);
      expect(find.text('89'), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
    });

    testWidgets('meta appears below subtitle', (tester) async {
      await tester.pumpWidget(
        _app(
          const AppTile(
            icon: AppIcons.folder,
            title: 'Result',
            subtitle: 'x',
            meta: Text('Matched in text'),
          ),
        ),
      );
      expect(find.text('x'), findsOneWidget);
      expect(find.text('Matched in text'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Matched in text')).dy,
        greaterThan(tester.getTopLeft(find.text('x')).dy),
      );
    });
  });

  group('AppSection', () {
    testWidgets('AppSection shows a heading, tiles and an optional divider', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const Column(
            children: [
              AppSection(
                title: 'General',
                divider: false,
                children: [
                  AppTile(icon: AppIcons.settings, title: 'Appearance'),
                ],
              ),
              AppSection(
                title: 'About',
                children: [AppTile(icon: AppIcons.cloud, title: 'Version')],
              ),
            ],
          ),
        ),
      );
      expect(find.text('General'), findsOneWidget);
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.byType(Divider), findsOneWidget);
      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.text('About')),
        matchesSemantics(label: 'About', isHeader: true),
      );
      handle.dispose();
    });

    testWidgets('flat section has a heading and one-pixel row separators', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const AppSection(
            title: 'Knowledge',
            flat: true,
            divider: true,
            children: [Text('a'), Text('b')],
          ),
        ),
      );
      expect(find.text('Knowledge'), findsOneWidget);
      final dividers = tester
          .widgetList<Divider>(find.byType(Divider))
          .toList();
      expect(dividers, hasLength(3));
      expect(dividers.every((divider) => divider.height == 1), isTrue);
    });

    testWidgets('section header supports count, trailing and accessible taps', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const AppSectionHeader(title: 'Overdue', count: 2)),
      );
      expect(find.text('Overdue · 2'), findsOneWidget);
      expect(find.text('Overdue'), findsNothing);

      await tester.pumpWidget(_app(const AppSectionHeader(title: 'Overdue')));
      expect(find.text('Overdue'), findsOneWidget);
      expect(find.byType(InkWell), findsNothing);

      await tester.pumpWidget(
        _app(
          const AppSectionHeader(
            title: 'Overdue',
            trailing: Icon(Icons.more_horiz),
          ),
        ),
      );
      expect(find.byIcon(Icons.more_horiz), findsOneWidget);

      var taps = 0;
      await tester.pumpWidget(
        _app(AppSectionHeader(title: 'Overdue', onTap: () => taps++)),
      );
      expect(find.byType(InkWell), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.text('Overdue')),
        matchesSemantics(
          isHeader: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
          label: 'Overdue',
        ),
      );
      final header = find.byType(AppSectionHeader);
      expect(tester.getSize(header).height, greaterThanOrEqualTo(48));
      await tester.tap(find.text('Overdue'));
      expect(taps, 1);
      semantics.dispose();
    });
  });

  group('AppSheet', () {
    Future<void> open(WidgetTester tester, WidgetBuilder builder) async {
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppSheet<void>(context, builder: builder),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('shows one handle, title, subtitle, trailing and children', (
      tester,
    ) async {
      var skipped = 0;
      await open(
        tester,
        (context) => AppSheet(
          title: 'From whom?',
          subtitle: 'Shared text',
          trailing: TextButton(
            onPressed: () => skipped++,
            child: const Text('Skip'),
          ),
          children: const [ListTile(title: Text('Ada'))],
        ),
      );
      expect(find.text('From whom?'), findsOneWidget);
      expect(find.text('Shared text'), findsOneWidget);
      expect(find.text('Ada'), findsOneWidget);
      await tester.tap(find.text('Skip'));
      expect(skipped, 1);
      // showAppSheet turns the Material drag handle off: AppSheet draws its own.
      final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
      expect(sheet.showDragHandle, isFalse);
      final title = tester.widget<Text>(find.text('From whom?'));
      expect(
        title.style,
        Theme.of(tester.element(find.text('Ada'))).textTheme.titleLarge,
      );
    });

    testWidgets('long content scrolls instead of overflowing', (tester) async {
      await open(
        tester,
        (context) => AppSheet(
          title: 'Many',
          children: [
            for (var i = 0; i < 60; i++) ListTile(title: Text('Row $i')),
          ],
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Row 0'), findsOneWidget);
      expect(find.text('Row 59').hitTestable(), findsNothing);
    });

    testWidgets('body variant bounds a list that scrolls itself', (
      tester,
    ) async {
      await open(
        tester,
        (context) => AppSheet.body(
          title: 'Pick',
          child: ListView(
            shrinkWrap: true,
            children: [
              for (var i = 0; i < 60; i++) ListTile(title: Text('Item $i')),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Pick'), findsOneWidget);
      expect(find.text('Item 0'), findsOneWidget);
    });
  });

  group('showConfirmDialog', () {
    Future<bool?> ask(
      WidgetTester tester, {
      required String tap,
      bool destructive = false,
    }) async {
      bool? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showConfirmDialog(
                context,
                title: 'Delete calendar?',
                message: 'Remove Work from TyLog?',
                confirmLabel: 'Delete',
                confirmKey: const ValueKey('confirm'),
                destructive: destructive,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      if (destructive) {
        final button = tester.widget<FilledButton>(
          find.byKey(const ValueKey('confirm')),
        );
        final scheme = anthorumColorScheme(Brightness.light);
        expect(button.style?.backgroundColor?.resolve({}), scheme.error);
        expect(button.style?.foregroundColor?.resolve({}), scheme.onError);
      }
      await tester.tap(find.text(tap));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('confirm returns true', (tester) async {
      expect(await ask(tester, tap: 'Delete'), isTrue);
    });

    testWidgets('cancel returns false', (tester) async {
      expect(await ask(tester, tap: 'Cancel'), isFalse);
    });

    testWidgets('destructive confirm is error-coloured', (tester) async {
      expect(await ask(tester, tap: 'Delete', destructive: true), isTrue);
    });
  });

  testWidgets('showSnack shows a floating message with action and duration', (
    tester,
  ) async {
    var undone = 0;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showSnack(
              context,
              'Moved',
              duration: const Duration(seconds: 10),
              action: SnackBarAction(label: 'Undo', onPressed: () => undone++),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Moved'), findsOneWidget);
    expect(
      tester.widget<SnackBar>(find.byType(SnackBar)).duration,
      const Duration(seconds: 10),
    );
    await tester.tap(find.text('Undo'));
    expect(undone, 1);
  });

  testWidgets('showSnack with persist false leaves even with an action', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showSnack(
              context,
              'Passage saved',
              persist: false,
              action: SnackBarAction(label: 'Actions', onPressed: () {}),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Passage saved'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Passage saved'), findsNothing);
  });

  group('LibraryToolbar', () {
    Future<void> pump(
      WidgetTester tester, {
      required Size size,
      List<Widget> trailing = const [],
      List<Widget> chips = const [],
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          LibraryToolbar(
            controller: controller,
            hintText: 'Search notes',
            onChanged: (_) {},
            trailing: trailing,
            chips: chips,
          ),
        ),
      );
    }

    Padding outer(WidgetTester tester) => tester.widget<Padding>(
      find
          .descendant(
            of: find.byType(LibraryToolbar),
            matching: find.byType(Padding),
          )
          .first,
    );

    testWidgets('portrait keeps 8dp gaps and full chip targets', (
      tester,
    ) async {
      var picked = false;
      await pump(
        tester,
        size: const Size(400, 800),
        trailing: [
          IconButton(
            tooltip: 'Sort',
            icon: const Icon(Icons.sort),
            onPressed: () {},
          ),
        ],
        chips: [
          LibraryFilterChip(
            label: 'Person',
            icon: AppIcons.folder,
            selected: false,
            onSelected: (value) => picked = value,
          ),
        ],
      );
      expect(
        outer(tester).padding,
        const EdgeInsets.symmetric(horizontal: kSpace16, vertical: kSpace8),
      );
      expect(find.byTooltip('Sort'), findsOneWidget);
      final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip));
      expect(chip.materialTapTargetSize, isNull);
      expect(
        tester.getSize(find.byType(ChoiceChip)).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      await tester.tap(find.text('Person'));
      expect(picked, isTrue);
    });

    testWidgets('a chip with an icon shows no check mark (T83)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          Row(
            children: [
              LibraryFilterChip(
                label: 'Person',
                icon: AppIcons.folder,
                selected: true,
                onSelected: (_) {},
              ),
              LibraryFilterChip(
                label: 'All',
                selected: true,
                onSelected: (_) {},
              ),
            ],
          ),
        ),
      );
      final chips = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .toList();
      expect(chips[0].showCheckmark, isFalse);
      expect(chips[1].showCheckmark, isNot(isFalse));
    });

    testWidgets('phone landscape drops vertical gaps and shrinks chips', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(800, 400),
        chips: [
          LibraryFilterChip(label: 'All', selected: true, onSelected: (_) {}),
        ],
      );
      expect(
        outer(tester).padding,
        const EdgeInsets.symmetric(horizontal: kSpace16),
      );
      expect(
        tester
            .widget<ChoiceChip>(find.byType(ChoiceChip))
            .materialTapTargetSize,
        MaterialTapTargetSize.shrinkWrap,
      );
    });

    testWidgets('many chips scroll sideways instead of overflowing', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(320, 640),
        chips: [
          for (var i = 0; i < 12; i++)
            LibraryFilterChip(
              label: 'Kind $i',
              count: i,
              selected: i == 0,
              onSelected: (_) {},
            ),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Kind 0 · 0'), findsOneWidget);
      expect(find.text('Kind 11 · 11').hitTestable(), findsNothing);
    });

    testWidgets('no chip row is built without chips', (tester) async {
      await pump(tester, size: const Size(400, 800));
      expect(find.byType(SingleChildScrollView), findsNothing);
    });

    testWidgets('can hide search and place actions in the chip row', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          LibraryToolbar(
            controller: controller,
            hintText: 'Search notes',
            onChanged: (_) {},
            showSearch: false,
            filtersKey: const Key('filters'),
            chips: [
              LibraryFilterChip(
                label: 'All',
                selected: true,
                onSelected: (_) {},
              ),
            ],
            trailing: [
              IconButton(
                tooltip: 'Sort',
                icon: const Icon(Icons.sort),
                onPressed: () {},
              ),
              IconButton(
                tooltip: 'Group',
                icon: const Icon(Icons.grid_view),
                onPressed: () {},
              ),
            ],
          ),
        ),
      );
      expect(find.byType(AppSearchField), findsNothing);
      expect(find.byKey(const Key('filters')), findsOneWidget);
      expect(find.byTooltip('Sort'), findsOneWidget);
      expect(find.byTooltip('Group'), findsOneWidget);
    });

    testWidgets('hidden search with no filters has zero height', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          LibraryToolbar(
            controller: controller,
            hintText: 'Search notes',
            onChanged: (_) {},
            showSearch: false,
          ),
        ),
      );
      expect(tester.getSize(find.byType(LibraryToolbar)).height, 0);
    });

    testWidgets('search remains visible by default', (tester) async {
      await pump(tester, size: const Size(400, 800));
      expect(find.byType(AppSearchField), findsOneWidget);
    });
  });

  group('FilterChipRow', () {
    List<Widget> chips() => [
      for (var index = 0; index < 10; index++)
        LibraryFilterChip(
          label: 'Filter $index',
          selected: false,
          onSelected: (_) {},
        ),
    ];

    testWidgets('scrolls ten chips horizontally and preserves their order', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 360,
            child: FilterChipRow(
              chips: chips(),
              rowKey: const Key('filter-row'),
            ),
          ),
        ),
      );
      final row = find.byKey(const Key('filter-row'));
      expect(tester.widget(row), isA<SingleChildScrollView>());
      expect(find.byType(LibraryFilterChip), findsNWidgets(10));
      expect(
        tester.getSize(row).width,
        lessThan(tester.getSize(find.byType(Row).last).width),
      );
      await tester.drag(row, const Offset(-240, 0));
      await tester.pumpAndSettle();
      expect(find.text('Filter 0').hitTestable(), findsNothing);
      expect(find.text('Filter 9'), findsOneWidget);
      expect(
        tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .toList(),
        orderedEquals([
          'Filter 0',
          'Filter 1',
          'Filter 2',
          'Filter 3',
          'Filter 4',
          'Filter 5',
          'Filter 6',
          'Filter 7',
          'Filter 8',
          'Filter 9',
        ]),
      );
    });

    testWidgets('keeps trailing action pinned while chips scroll', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 360,
            child: FilterChipRow(
              chips: chips(),
              trailing: const SizedBox(
                key: Key('pinned-action'),
                width: 48,
                height: 48,
              ),
              rowKey: const Key('filter-row'),
            ),
          ),
        ),
      );
      final action = find.byKey(const Key('pinned-action'));
      final before = tester.getCenter(action).dx;
      await tester.drag(
        find.byKey(const Key('filter-row')),
        const Offset(-240, 0),
      );
      await tester.pumpAndSettle();
      final after = tester.getCenter(action).dx;
      expect(after, before);
    });
  });

  testWidgets('AppEmptyState.error shows the reason and a retry', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      _app(
        AppEmptyState.error(
          title: 'Could not read jobs',
          hint: 'Storage is unavailable',
          primaryAction: FilledButton(
            onPressed: () => retries++,
            child: const Text('Retry'),
          ),
        ),
      ),
    );
    expect(find.text('Storage is unavailable'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byIcon(AppIcons.warning));
    expect(icon.color, anthorumColorScheme(Brightness.light).error);
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
    final handle = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.text('Could not read jobs')),
      matchesSemantics(label: 'Could not read jobs', isLiveRegion: true),
    );
    handle.dispose();
  });

  testWidgets('AppEmptyState.error keeps raw details behind a button', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const AppEmptyState.error(
          title: 'Could not load sync status',
          hint: 'Check the connection, then retry.',
          details: 'SocketException: Connection refused (errno 111)',
        ),
      ),
    );
    expect(find.textContaining('SocketException'), findsNothing);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(
        SelectableText,
        'SocketException: Connection refused (errno 111)',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('AppSheet rows line up with the sheet title', (tester) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppSheet<void>(
              context,
              builder: (_) => const AppSheet(
                title: 'Which text?',
                children: [ListTile(title: Text('Original'))],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Original')).dx,
      tester.getTopLeft(find.text('Which text?')).dx,
    );
  });

  testWidgets('AppEmptyState hides hint and actions while loading', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        AppEmptyState(
          icon: AppIcons.daily,
          title: 'Indexing…',
          hint: 'Write in Today.',
          loading: true,
          primaryAction: FilledButton(
            onPressed: () {},
            child: const Text('New'),
          ),
        ),
      ),
    );
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(find.text('Write in Today.'), findsNothing);
    expect(find.text('New'), findsNothing);
    // Same height as the icon, so the title stays put when loading ends.
    expect(
      tester
          .getSize(
            find
                .ancestor(
                  of: find.byType(LoadingIndicator),
                  matching: find.byType(SizedBox),
                )
                .first,
          )
          .height,
      greaterThanOrEqualTo(kIconLarge),
    );
  });

  testWidgets('AppEmptyState icon is the large focal size', (tester) async {
    await tester.pumpWidget(
      _app(
        const AppEmptyState(
          icon: AppIcons.daily,
          title: 'No notes yet',
          hint: 'Write in Today.',
        ),
      ),
    );
    expect(tester.widget<Icon>(find.byType(Icon)).size, kIconLarge);
  });

  group('AppSearchField', () {
    testWidgets('reports text, clears it and lines up inside a sheet', (
      tester,
    ) async {
      final changes = <String>[];
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppSheet<void>(
                context,
                builder: (_) => AppSheet(
                  title: 'Choose note',
                  children: [
                    AppSearchField(
                      fieldKey: const Key('search'),
                      hintText: 'Filter notes',
                      onChanged: changes.add,
                    ),
                  ],
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const Key('search'))).dx,
        tester.getTopLeft(find.text('Choose note')).dx,
      );
      expect(find.byTooltip('Clear search'), findsNothing);
      await tester.enterText(find.byKey(const Key('search')), 'ana');
      await tester.pump();
      expect(changes.last, 'ana');
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(changes.last, '');
      expect(find.text('ana'), findsNothing);
      expect(find.byTooltip('Clear search'), findsNothing);
    });

    testWidgets('uses the caller controller when given', (tester) async {
      final controller = TextEditingController(text: 'travel');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          AppSearchField(
            controller: controller,
            hintText: 'Search',
            onChanged: (_) {},
          ),
        ),
      );
      expect(find.text('travel'), findsOneWidget);
      expect(find.byTooltip('Clear search'), findsOneWidget);
    });
  });

  group('RecordCard', () {
    final columns = <TableColumn>[
      const TableColumn(
        'organization',
        ColumnType.entity,
        label: 'Organization',
      ),
      const TableColumn('email', ColumnType.email, label: 'Email'),
      TableColumn(
        'role',
        ColumnType.select,
        label: 'Role',
        options: ['Engineer'],
      ),
      const TableColumn(
        'part_of',
        ColumnType.entity,
        label: 'Part of',
        readOnly: true,
      ),
    ];

    List<({TableColumn column, String value})> fields({
      bool roleEmpty = false,
    }) => [
      (column: columns[0], value: 'Northwind Labs'),
      (column: columns[1], value: 'mara@x.org'),
      (column: columns[2], value: roleEmpty ? '' : 'Engineer'),
      (column: columns[3], value: ''),
    ];

    testWidgets('shows title, fields, pills and editable empty placeholder', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(RecordCard(title: 'Mara Voss', fields: fields(roleEmpty: true))),
      );

      expect(find.text('Mara Voss'), findsOneWidget);
      expect(find.text('Organization'), findsOneWidget);
      expect(find.text('Email'), findsOneWidget);
      expect(find.text('Role'), findsOneWidget);
      expect(find.text('Part of'), findsNothing);
      expect(find.text('Northwind Labs'), findsOneWidget);
      expect(find.text('mara@x.org'), findsOneWidget);
      expect(find.text('+ add'), findsOneWidget);
      expect(find.text('Engineer'), findsNothing);
      expect(find.byType(PropertyPill), findsOneWidget);
    });

    testWidgets('card and field taps bubble, and tap target meets minimum', (
      tester,
    ) async {
      var taps = 0;
      var longPresses = 0;
      await tester.pumpWidget(
        _app(
          RecordCard(
            title: 'Mara Voss',
            fields: fields(),
            onTap: () => taps++,
            onLongPress: () => longPresses++,
          ),
        ),
      );
      expect(
        tester.getSize(find.byType(RecordCard)).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      await tester.tap(find.text('Mara Voss'));
      expect(taps, 1);
      await tester.longPress(find.text('Mara Voss'));
      expect(longPresses, 1);
      await tester.tap(find.byType(PropertyField).first);
      expect(taps, 2);
    });

    testWidgets('long title wraps at 320 dp without overflow', (tester) async {
      await tester.pumpWidget(
        _app(
          const SizedBox(
            width: 320,
            child: RecordCard(
              title: 'Dr. Alexandra Wojciechowska-Lindqvist',
              fields: [],
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<Text>(find.text('Dr. Alexandra Wojciechowska-Lindqvist'))
            .maxLines,
        2,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('locked cards show lock icons and variant text colors', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(RecordCard(title: 'Mara Voss', fields: fields(), locked: true)),
      );
      expect(find.byIcon(Icons.lock), findsOneWidget);
      expect(find.byIcon(Icons.mail), findsOneWidget);
      final expected = Theme.of(
        tester.element(find.text('Mara Voss')),
      ).colorScheme.onSurfaceVariant;
      for (final label in ['Mara Voss', 'Organization', 'Email', 'Role']) {
        final text = tester.widget<Text>(find.text(label));
        expect(text.style?.color, expected, reason: label);
      }
    });

    testWidgets('selected state has tinted background and checked checkbox', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(RecordCard(title: 'Mara Voss', fields: fields(), selected: true)),
      );
      final scheme = Theme.of(
        tester.element(find.text('Mara Voss')),
      ).colorScheme;
      final colors = <Color>[];
      for (final finder in [
        find.byType(ColoredBox),
        find.byType(DecoratedBox),
      ]) {
        for (final element in finder.evaluate()) {
          final widget = element.widget;
          if (widget is ColoredBox) colors.add(widget.color);
          if (widget is DecoratedBox && widget.decoration is BoxDecoration) {
            final color = (widget.decoration as BoxDecoration).color;
            if (color != null) colors.add(color);
          }
        }
      }
      // A selected record has the secondaryContainer band (W55.T41).
      expect(colors, contains(scheme.secondaryContainer));
      final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
      expect(checkbox.value, isTrue);

      await tester.pumpWidget(
        _app(RecordCard(title: 'Mara Voss', fields: fields())),
      );
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('uses token left inset and title to field spacing', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(RecordCard(title: 'Mara Voss', fields: fields())),
      );
      final title = tester.getTopLeft(find.text('Mara Voss'));
      final card = tester.getTopLeft(find.byType(RecordCard));
      expect(title.dx - card.dx, kSpace16);
      final titleRect = tester.getRect(find.text('Mara Voss'));
      final firstFieldRect = tester.getRect(find.byType(PropertyField).first);
      expect(firstFieldRect.top - titleRect.bottom, kSpace16);
    });
  });

  group('read-only fields and locks (T82, T86)', () {
    const title = TableColumn('Title', ColumnType.text, readOnly: true);
    const tags = TableColumn('Tags', ColumnType.multiSelect, readOnly: true);
    const partOf = TableColumn(
      'part_of',
      ColumnType.entity,
      label: 'Part of',
      readOnly: true,
    );
    const managed = TableColumn(
      'source',
      ColumnType.text,
      readOnly: true,
      managed: true,
    );
    const email = TableColumn('email', ColumnType.email, label: 'Email');

    testWidgets('a card hides empty read-only fields, keeps editable ones', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          RecordCard(
            title: 'Mara',
            fields: const [
              (column: partOf, value: ''),
              (column: tags, value: ''),
              (column: managed, value: ''),
              (column: email, value: ''),
            ],
          ),
        ),
      );
      expect(find.text('Part of'), findsNothing);
      expect(find.text('Tags'), findsNothing);
      expect(find.text('source'), findsNothing);
      expect(find.text('Email'), findsOneWidget);
      expect(find.text('+ add'), findsOneWidget);
    });

    testWidgets('a locked card hides every empty field', (tester) async {
      await tester.pumpWidget(
        _app(
          RecordCard(
            title: 'Mara',
            locked: true,
            fields: const [(column: email, value: '')],
          ),
        ),
      );
      expect(find.text('Email'), findsNothing);
    });

    testWidgets('the peek hides empty read-only fields only', (tester) async {
      await tester.pumpWidget(
        _app(
          RecordProperties(
            columns: const [title, partOf, tags, managed, email],
            values: const ['Mara', '', '', '', ''],
            onChanged: (_, _) {},
          ),
        ),
      );
      expect(find.text('Part of'), findsNothing);
      expect(find.text('Tags'), findsNothing);
      expect(find.text('source'), findsNothing);
      expect(find.text('Email'), findsOneWidget);
    });

    testWidgets('a locked peek hides empty fields, shows filled with a lock', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          RecordProperties(
            columns: const [title, email, managed],
            values: const ['Mara', 'm@x.org', ''],
            onChanged: (_, _) {},
            lockedReason: 'pack',
          ),
        ),
      );
      expect(find.text('source'), findsNothing);
      expect(find.byIcon(Icons.lock), findsOneWidget);
    });

    testWidgets('Title, Tags and Part of rows show no lock', (tester) async {
      await tester.pumpWidget(
        _app(
          RecordProperties(
            includeFirst: true,
            columns: const [title, tags, partOf],
            values: const ['Mara', 'a, b', '[[Team]]'],
            onChanged: (_, _) {},
          ),
        ),
      );
      expect(find.byIcon(Icons.lock), findsNothing);
      expect(find.text('Mara'), findsOneWidget);
    });

    testWidgets('tags show as one pill per tag', (tester) async {
      await tester.pumpWidget(
        _app(
          RecordCard(
            title: 'Mara',
            fields: const [(column: tags, value: 'lab, pi')],
          ),
        ),
      );
      expect(
        tester
            .widgetList<PropertyPill>(find.byType(PropertyPill))
            .map((p) => p.label),
        ['lab', 'pi'],
      );
    });
  });

  testWidgets(
    'search field keeps its name for screen readers once typed in (AU.5)',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _app(AppSearchField(hintText: 'Search notes', onChanged: (_) {})),
      );
      await tester.enterText(find.byType(TextField), 'tylog');
      await tester.pump();
      final node = tester.getSemantics(find.byType(TextField));
      expect(node.label, startsWith('Search notes'));
      expect(node.value, 'tylog');
      semantics.dispose();
    },
  );
}
