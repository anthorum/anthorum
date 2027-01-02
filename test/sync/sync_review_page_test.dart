import 'dart:async';

import 'package:anthorum/app_mobile/sync_flow.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/sync_when.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/sync_review_page.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/memory_vault.dart';

/// Whether sync was still held back when the paired device was asked.
class _Peer extends Fake implements P2pService {
  final held = <bool>[];

  @override
  String get vaultId => 'garden';

  @override
  Future<bool> syncWith(String peerId, {bool patient = false}) async {
    held.add(SyncWhen.instance.holds(vaultId));
    return true;
  }
}

class _Host extends Fake implements SyncHost {
  _Host(this.workspace, this.p2pService);

  @override
  late BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  final P2pService p2pService;
  @override
  VaultRegistry? get vaultRegistry => null;
  @override
  VaultEntry? get activeRegistryEntry => null;
}

SyncReviewItem _item(
  String path,
  SyncReviewAction action, {
  bool here = false,
  String? from,
}) => SyncReviewItem(path: path, action: action, here: here, from: from);

final _deletions = [
  _item('notes/new.typ', SyncReviewAction.add),
  _item('notes/soil.typ', SyncReviewAction.delete),
  _item('notes/seeds.typ', SyncReviewAction.delete),
  _item('notes/shed.typ', SyncReviewAction.delete, here: true),
  _item('notes/b.typ', SyncReviewAction.move, from: 'notes/a.typ'),
];

final _harmless = [_item('notes/new.typ', SyncReviewAction.change, here: true)];

/// Opens the page over a first one, so that its result can be read.
Future<List<Object?>> _open(
  WidgetTester tester, {
  required List<SyncReviewItem> items,
  required Future<bool> Function(SyncReviewAnswer) onAnswer,
  Size size = const Size(360, 800),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final results = <Object?>[];
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => SyncReviewPage(
                    review: SyncReview(
                      remote: null,
                      at: DateTime.utc(2026),
                      items: items,
                    ),
                    remoteName: 'Nextcloud',
                    titleOf: (path) => path.split('/').last,
                    onAnswer: onAnswer,
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return results;
}

void main() {
  testWidgets('a yes for a paired device starts the sync although sync '
      'waits', (tester) async {
    SyncWhen.instance.start(paces: {'wifi': 'asked'});
    addTearDown(() => SyncWhen.instance.start(paces: const {}));
    final workspace = WorkspaceController(taskScheduler: TaskScheduler())
      ..vault = Vault.withStorage(MemoryVault());
    final peer = _Peer();
    final host = _Host(workspace, peer);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            host.context = context;
            return const Scaffold();
          },
        ),
      ),
    );
    expect(SyncWhen.instance.holds(peer.vaultId), isTrue);

    unawaited(SyncFlow(host).showSyncDashboard());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final dashboard = tester.widget<SyncDashboardScreen>(
      find.byType(SyncDashboardScreen),
    );
    unawaited(
      dashboard.onBigSync!(
        SyncReview(remote: 'shed-phone', at: DateTime(2027), items: _harmless),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    Navigator.pop(tester.element(find.byType(SyncReviewPage)), true);
    await tester.pump(const Duration(seconds: 1));

    expect(peer.held, [false]);

    await tester.pumpWidget(const SizedBox());
    SyncWhen.instance.stop();
    workspace.dispose();
  });

  testWidgets('says what would happen, deletions first', (tester) async {
    await _open(tester, items: _deletions, onAnswer: (_) async => true);

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(
      top('2 files would be deleted on Nextcloud'),
      lessThan(top('1 file would be deleted on this device')),
    );
    expect(
      top('1 file would be deleted on this device'),
      lessThan(top('1 file would be added on Nextcloud')),
    );
    expect(find.text('1 file would be moved on Nextcloud'), findsOneWidget);
    expect(find.text('Nothing in this list has happened yet.'), findsOneWidget);
    expect(top('soil.typ'), lessThan(top('new.typ')));
    expect(find.text('Sync now'), findsNothing);
  });

  testWidgets('a moved file shows where it was', (tester) async {
    await _open(
      tester,
      items: [
        _item('notes/b.typ', SyncReviewAction.move, from: 'notes/a.typ'),
      ],
      onAnswer: (_) async => true,
    );
    expect(find.text('Moved · Nextcloud · was notes/a.typ'), findsOneWidget);
  });

  for (final (label, answer) in [
    ('Keep the 3 files', SyncReviewAnswer.keepDeleted),
    ('Delete 3 files', SyncReviewAnswer.sync),
  ]) {
    testWidgets('$label answers and closes with true', (tester) async {
      final answers = <SyncReviewAnswer>[];
      final results = await _open(
        tester,
        items: _deletions,
        onAnswer: (answer) async {
          answers.add(answer);
          return true;
        },
      );
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(answers, [answer]);
      expect(results, [true]);
    });
  }

  testWidgets('one deleted file is said as one', (tester) async {
    await _open(
      tester,
      items: [_item('notes/a.typ', SyncReviewAction.delete)],
      onAnswer: (_) async => true,
    );
    expect(find.text('Keep the file'), findsOneWidget);
    expect(find.text('Delete 1 file'), findsOneWidget);
  });

  testWidgets('a changed list is said and closes with false', (tester) async {
    final results = await _open(
      tester,
      items: _harmless,
      onAnswer: (_) async => false,
    );
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(find.text('The list has changed. Look again.'), findsOneWidget);
    expect(results, [false]);
  });

  testWidgets('a second tap does nothing while it runs', (tester) async {
    final done = Completer<bool>();
    var calls = 0;
    final results = await _open(
      tester,
      items: _harmless,
      onAnswer: (_) {
        calls++;
        return done.future;
      },
    );
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    await tester.tap(find.text('Sync now'));
    await tester.tap(find.text('Decide later'));
    await tester.pump();
    expect(calls, 1);
    expect(results, isEmpty);
    done.complete(true);
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('a failure is said and the page stays', (tester) async {
    final results = await _open(
      tester,
      items: _harmless,
      onAnswer: (_) async => throw StateError('disk'),
    );
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not answer the sync'), findsOneWidget);
    expect(find.text('Check this sync'), findsOneWidget);
    expect(results, isEmpty);
  });

  testWidgets('Decide later closes without an answer', (tester) async {
    var calls = 0;
    final results = await _open(
      tester,
      items: _deletions,
      onAnswer: (_) async {
        calls++;
        return true;
      },
    );
    await tester.tap(find.text('Decide later'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(results, [null]);
  });

  for (final (name, size, scale) in [
    ('a small phone with large text', const Size(360, 800), 2.0),
    ('a wide window', const Size(1280, 800), 1.0),
    ('a wide window with large text', const Size(1280, 800), 2.0),
  ]) {
    testWidgets('fits $name', (tester) async {
      await _open(
        tester,
        items: _deletions,
        onAnswer: (_) async => true,
        size: size,
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      for (final label in [
        'Keep the 3 files',
        'Delete 3 files',
        'Decide later',
      ]) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
    });
  }
}
