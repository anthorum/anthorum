import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';

// No frame: design-system shell every Settings page uses, not a screen
/// One Settings page: a title bar with back arrow and a scrolling list.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ListView(
      padding: const EdgeInsets.symmetric(vertical: kSpace8),
      children: children,
    ),
  );
}
