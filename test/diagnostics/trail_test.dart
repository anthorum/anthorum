import 'package:anthorum/diagnostics/trail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class DiaryPage extends StatelessWidget {
  const DiaryPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        ListTile(
          key: const ValueKey('page-Dear diary'),
          leading: const Icon(Icons.bug_report_outlined),
          title: const Text('Dear diary'),
          onTap: () {},
        ),
        const SizedBox(height: 200, child: Text('only text')),
        const Toolbar(),
      ],
    ),
  );
}

class Toolbar extends StatelessWidget {
  const Toolbar({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Delete Dear diary',
    onPressed: () {},
    icon: const Icon(Icons.delete_outline),
  );
}

void main() {
  testWidgets('it names screens and buttons by code, never by label', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: DiaryPage()));
    final trail = Trail();
    bool press(Finder finder) =>
        trail.pressed(tester.getCenter(finder), tester.view.viewId);

    expect(press(find.byType(ListTile)), isTrue);
    expect(press(find.text('only text')), isFalse);
    expect(press(find.byType(IconButton)), isTrue);
    final steps = [
      for (final s in trail.steps) '${s['category']} ${s['message']}',
    ];
    expect(steps.first, 'screen DiaryPage');
    expect(steps[1], startsWith('press '));
    expect(
      steps.last,
      contains('icon ${Icons.delete_outline.codePoint.toRadixString(16)}'),
    );
    expect(steps.last, contains('in Toolbar'));
    expect('$steps', isNot(contains('diary')));
  });

  test('it keeps the newest steps', () {
    final trail = Trail();
    for (var i = 0; i < 100; i++) {
      trail.add('press', '$i');
    }
    expect(trail.steps.length, Trail.longest);
    expect(trail.steps.last['message'], '99');
  });
}
