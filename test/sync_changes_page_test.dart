import 'package:anthorum/p2p/sync_history.dart';
import 'package:anthorum/widgets/settings/sync_changes_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SyncChangeEntry _entry(
  int minute,
  String path,
  SyncChangeKind kind, {
  required bool incoming,
  String vaultId = 'v1',
  String? remote = 'node-studio',
  String? title,
}) => SyncChangeEntry(
  vaultId: vaultId,
  title: title,
  change: SyncChange(
    at: DateTime.utc(2026, 1, 5, 10, minute),
    path: path,
    kind: kind,
    incoming: incoming,
    remote: remote,
  ),
);

final _entries = [
  _entry(1, 'notes/soil.typ', SyncChangeKind.changed, incoming: false),
  _entry(
    2,
    'notes/garden.typ',
    SyncChangeKind.changed,
    incoming: true,
    title: 'Garden plan',
  ),
  _entry(
    3,
    'files/seeds.pdf',
    SyncChangeKind.deleted,
    incoming: true,
    vaultId: 'v2',
    remote: 'node-pocket',
  ),
];

Widget _page({
  List<SyncChangeEntry>? entries,
  Future<String?> Function(SyncChangeEntry entry)? onOpen,
  String? nodeId,
  String? vaultId,
}) => MaterialApp(
  home: SyncChangesPage(
    load: () async => entries ?? _entries,
    deviceNames: const {
      'node-studio': 'Studio PC',
      'node-pocket': 'Pocket phone',
    },
    vaultNames: const {'v1': 'Allotment', 'v2': 'Shed'},
    onOpen: onOpen ?? (_) async => null,
    nodeId: nodeId,
    vaultId: vaultId,
  ),
);

void main() {
  test('each change says what it did', () {
    String label(SyncChangeKind kind, bool incoming) =>
        syncChangeLabel(_entry(0, 'a', kind, incoming: incoming).change);
    expect(label(SyncChangeKind.changed, true), 'Received');
    expect(label(SyncChangeKind.changed, false), 'Sent');
    expect(label(SyncChangeKind.deleted, true), 'Deleted here');
    expect(label(SyncChangeKind.deleted, false), 'Deleted there');
    expect(label(SyncChangeKind.renamed, true), 'Renamed');
    expect(label(SyncChangeKind.conflict, true), 'Conflict');
  });

  testWidgets('newest first, named by title or file', (tester) async {
    await tester.pumpWidget(_page());
    await tester.pumpAndSettle();

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('seeds.pdf'), lessThan(top('Garden plan')));
    expect(top('Garden plan'), lessThan(top('soil.typ')));
    expect(
      find.textContaining('Deleted here · Pocket phone · Shed'),
      findsOneWidget,
    );
  });

  testWidgets('opened from a device, only its changes show', (tester) async {
    await tester.pumpWidget(_page(nodeId: 'node-pocket'));
    await tester.pumpAndSettle();

    expect(find.text('seeds.pdf'), findsOneWidget);
    expect(find.text('Garden plan'), findsNothing);

    await tester.tap(find.byKey(const Key('database-chip-all')));
    await tester.pumpAndSettle();
    expect(find.text('Garden plan'), findsOneWidget);
  });

  testWidgets('opened from a vault, only its changes show', (tester) async {
    await tester.pumpWidget(_page(vaultId: 'v1'));
    await tester.pumpAndSettle();

    expect(find.text('Garden plan'), findsOneWidget);
    expect(find.text('seeds.pdf'), findsNothing);
  });

  testWidgets('a tap says why a file cannot open', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      _page(
        onOpen: (entry) async {
          opened.add(entry.change.path);
          return 'Open the vault Shed to see seeds.pdf.';
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('seeds.pdf'));
    await tester.pumpAndSettle();
    expect(opened, ['files/seeds.pdf']);
    expect(find.text('Open the vault Shed to see seeds.pdf.'), findsOneWidget);
  });

  testWidgets('a history that cannot be read says so and tries again', (
    tester,
  ) async {
    var broken = true;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncChangesPage(
          load: () async => broken ? throw StateError('gone') : _entries,
          deviceNames: const {},
          vaultNames: const {},
          onOpen: (_) async => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No changes yet'), findsNothing);
    expect(find.text('Could not read the activity'), findsOneWidget);

    broken = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Garden plan'), findsOneWidget);
  });

  testWidgets('empty history says where it starts', (tester) async {
    await tester.pumpWidget(_page(entries: const []));
    await tester.pumpAndSettle();

    expect(find.text('No changes yet'), findsOneWidget);
    expect(
      find.text('History starts with this version of the app.'),
      findsOneWidget,
    );
  });
}
