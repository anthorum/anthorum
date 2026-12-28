import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android taps every Magic action and keeps IME input alive', (
    tester,
  ) async {
    final key = GlobalKey<_NativeMagicHarnessState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: _NativeMagicHarness(key: key)),
      ),
    );
    await tester.pumpAndSettle();

    for (final action in MagicAction.values) {
      final harness = key.currentState!;
      harness.reset();
      await tester.pump();

      final field = find.byKey(const Key('rich-journal-editor'));
      final textField = tester.widget<TextField>(field);
      // Focus directly because showKeyboard attaches the test input client but
      // does not promise to change the widget's FocusNode on a physical device.
      // Avoid tapping: IME resize can move the field between iterations.
      textField.focusNode!.requestFocus();
      await tester.showKeyboard(field);
      harness.controller.selection = TextSelection.collapsed(
        offset: harness.controller.text.length,
      );
      // Settle, not pump: focus is applied in a scheduled callback and the dock
      // then expands through a 150ms AnimatedSize from height zero. A single
      // pump leaves the button either absent or unhittable.
      await tester.pumpAndSettle();
      if (find.byTooltip('Add to page').evaluate().isEmpty) {
        await tester.drag(find.byType(ListView), const Offset(-1000, 0));
        await tester.pumpAndSettle();
      }
      expect(
        find.byTooltip('Add to page'),
        findsOneWidget,
        reason: 'magic dock should be open for ${action.name}',
      );
      await tester.tap(find.byTooltip('Add to page'));
      await tester.pumpAndSettle();

      final choice = find.byKey(Key('native-magic-${action.name}'));
      await tester.scrollUntilVisible(
        choice,
        120,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();

      expect(textField.focusNode!.hasFocus, isTrue, reason: action.name);
      final sentinel = '|тест-${action.name}|';
      _typeComposing(harness.controller, sentinel);
      await tester.pump();
      harness.controller.value = harness.controller.value.copyWith(
        composing: TextRange.empty,
      );
      await tester.pump();

      expect(harness.controller.text, contains(sentinel));
      expect(
        harness.errors,
        isEmpty,
        reason:
            '${action.name}\n${harness.source}\n${harness.controller.value}',
      );
      expect(
        AnthorumDocument.parse(harness.source).toSource(),
        harness.source,
        reason: action.name,
      );
      expect(harness.source, contains(_sourceMarker(action)));
    }
  });
}

const _initialSource =
    '''#show: tylog.note.with(id: "test", title: "Test", kind: "note")
seed
''';

class _NativeMagicHarness extends StatefulWidget {
  const _NativeMagicHarness({super.key});

  @override
  State<_NativeMagicHarness> createState() => _NativeMagicHarnessState();
}

class _NativeMagicHarnessState extends State<_NativeMagicHarness> {
  final errors = <Object>[];
  late String source = _initialSource;
  late final controller = AnthorumEditingController(
    source: source,
    onSourceChanged: (value) => source = value,
    onError: errors.add,
    onProtectedTap: (_) {},
  );

  void reset() {
    errors.clear();
    source = _initialSource;
    controller.loadSource(source);
  }

  Future<void> _showMagicMenu() async {
    final request = await showModalBottomSheet<MagicRequest>(
      context: context,
      builder: (context) => ListView(
        children: [
          for (final action in MagicAction.values)
            ListTile(
              key: Key('native-magic-${action.name}'),
              title: Text(action == MagicAction.heading ? 'H1' : action.name),
              onTap: () => Navigator.pop(context, _requestFor(action)),
            ),
        ],
      ),
    );
    if (request != null &&
        request.action != MagicAction.report &&
        request.action != MagicAction.articles) {
      controller.applyMagic(request);
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnthorumRichEditor(controller: controller, onInsert: _showMagicMenu);
}

MagicRequest _requestFor(MagicAction action) => switch (action) {
  MagicAction.noteLink => const MagicRequest(
    action: MagicAction.noteLink,
    id: 'native-note',
    value: 'Native note',
  ),
  MagicAction.mention => const MagicRequest(
    action: MagicAction.mention,
    id: 'native-person',
    value: 'Ada',
  ),
  MagicAction.tag => const MagicRequest(
    action: MagicAction.tag,
    value: 'android',
  ),
  MagicAction.photo => _requestFor(MagicAction.attachment),
  MagicAction.list => const MagicRequest(action: MagicAction.list),
  MagicAction.task => const MagicRequest(
    action: MagicAction.task,
    id: 'native-task',
    value: 'Native task',
    due: '2026-07-14',
  ),
  MagicAction.time => const MagicRequest(
    action: MagicAction.time,
    value: '09:07',
  ),
  MagicAction.date => const MagicRequest(
    action: MagicAction.date,
    value: '2026-07-14',
  ),
  MagicAction.project => const MagicRequest(
    action: MagicAction.project,
    id: 'native-project',
    value: 'Native project',
  ),
  MagicAction.citation => const MagicRequest(
    action: MagicAction.citation,
    value: 'smith2026',
  ),
  MagicAction.attachment || MagicAction.audio => const MagicRequest(
    action: MagicAction.attachment,
    value: 'assets/native.png',
    kind: 'image',
  ),
  MagicAction.heading => const MagicRequest(action: MagicAction.heading),
  MagicAction.bold => const MagicRequest(action: MagicAction.bold),
  MagicAction.italic => const MagicRequest(action: MagicAction.italic),
  MagicAction.strike => const MagicRequest(action: MagicAction.strike),
  MagicAction.underline => const MagicRequest(action: MagicAction.underline),
  MagicAction.mono => const MagicRequest(action: MagicAction.mono),
  MagicAction.highlight => const MagicRequest(action: MagicAction.highlight),
  MagicAction.block => const MagicRequest(
    action: MagicAction.block,
    value: '#pagebreak()',
  ),
  MagicAction.table => const MagicRequest(
    action: MagicAction.table,
    rows: 2,
    columns: 3,
  ),
  MagicAction.equation => const MagicRequest(
    action: MagicAction.equation,
    value: 'x + 1',
  ),
  MagicAction.report => const MagicRequest(action: MagicAction.report),
  MagicAction.articles => const MagicRequest(action: MagicAction.articles),
  MagicAction.draft => const MagicRequest(
    action: MagicAction.draft,
    value: 'native draft',
  ),
};

void _typeComposing(AnthorumEditingController controller, String text) {
  final selection = controller.selection;
  final start = selection.isValid ? selection.start : controller.text.length;
  final end = selection.isValid ? selection.end : controller.text.length;
  final next = controller.text.replaceRange(start, end, text);
  controller.value = TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + text.length),
    composing: TextRange(start: start, end: start + text.length),
  );
}

String _sourceMarker(MagicAction action) => switch (action) {
  MagicAction.noteLink || MagicAction.project => '#tylog.ref-note(',
  // Same shape as noteLink now — the '@'-prefixed body was retired.
  MagicAction.mention => '#tylog.ref-note("native-person")[Ada]',
  MagicAction.photo => '#tylog.attachment(',
  MagicAction.list => '- ',
  MagicAction.tag => '#tylog.tag(',
  MagicAction.task => '#tylog.task(',
  MagicAction.time => '09:07',
  MagicAction.date => '#tylog.date-ref(',
  MagicAction.citation => '@smith2026',
  MagicAction.attachment || MagicAction.audio => '#tylog.attachment(',
  MagicAction.heading => '= |тест-heading|',
  MagicAction.bold => '#strong[',
  MagicAction.italic => '#emph[',
  MagicAction.strike => '#strike[',
  MagicAction.underline => '#underline[',
  MagicAction.mono => '`',
  MagicAction.highlight => '#highlight[',
  MagicAction.block => '#pagebreak()',
  MagicAction.table => '#table(columns: 3',
  MagicAction.equation => r'$ x + 1 $', // on a line of its own
  MagicAction.report => '|тест-report|',
  MagicAction.articles => '|тест-articles|',
  MagicAction.draft => '#draft[native draft]',
};
