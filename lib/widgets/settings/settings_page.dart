import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';

// No frame: design-system shell every Settings page uses, not a screen
/// One Settings page: a title bar with back arrow and a scrolling list.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.title,
    required this.children,
    this.asList = false,
  });
  final String title;
  final List<Widget> children;

  /// Stops at the width of a list. For a page that also opens outside Settings,
  /// where it gets the whole window.
  final bool asList;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: LayoutBuilder(
      builder: (context, box) => ListView(
        padding: EdgeInsets.only(
          top: kSpace8,
          bottom: kSpace8,
          right: asList ? listEndInset(box.maxWidth) : 0,
        ),
        children: children,
      ),
    ),
  );
}
