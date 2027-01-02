import 'package:anthorum/app_mobile/do_flow.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/widgets/find_actions.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Host implements DoHost {
  _Host(this.context, this.workspace);

  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  bool get mounted => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  testWidgets('what the plus lacks is not promised there', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    );
    addTearDown(workspace.dispose);
    final context = tester.element(find.byType(SizedBox).first);
    final flow = DoFlow(_Host(context, workspace));
    for (final (surface, said) in const [
      (Surface.tables, 'tap the plus'),
      (Surface.habits, 'Source, write a line ```habits'),
      (Surface.diagrams, 'Source, write a line ```mermaid'),
    ]) {
      ScaffoldMessenger.of(context).clearSnackBars();
      await tester.pump();
      await flow.open(Find(surface, surface.label));
      await tester.pumpAndSettle();
      expect(find.textContaining(said), findsOneWidget);
    }
  });
}
