import 'package:anthorum_ui/ds/app_search_field.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:material_ui/material_ui.dart';

import 'action_results.dart';
import 'find_actions.dart';

// Surface: moreHelp
// Frame: help_page
/// Help: the jobs in a person's words, each opening its place; then where
/// everything is, made from the app's own list of entries. Pops the [Find]
/// that was tapped.
class HelpPage extends StatefulWidget {
  const HelpPage({super.key, this.enabled = const {}});

  /// The extensions the open vault has on.
  final Set<String> enabled;

  @override
  State<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<HelpPage> {
  var _query = '';
  static const _tutorial = Find(Surface.vaultsTutorial, 'Open the tutorial');

  void _open(Find find) => Navigator.pop(context, find);

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().length >= 2; // findActions needs two
    final found = searching
        ? {for (final find in findActions(_query)) find.surface}
        : Surface.values.toSet();
    final entries = [
      for (final find in allFinds.take(listed))
        if (found.contains(find.surface)) find.surface,
    ];
    final rows = <Widget>[
      if (!searching) ...[
        const GroupHeading('How do I…'),
        for (final (question, find) in howDoI)
          FindTile(find, title: question, onTap: () => _open(find)),
        FindTile(
          _tutorial,
          title: 'Learn it step by step',
          subtitle: 'Ten short lessons in a box of their own',
          onTap: () => _open(_tutorial),
        ),
        const Divider(),
      ],
      const GroupHeading('Where everything is'),
      AppSearchField(
        key: const ValueKey('help-search-box'),
        fieldKey: const ValueKey('help-search'),
        hintText: 'Search this list',
        onChanged: (value) => setState(() => _query = value),
      ),
      for (final place in SurfacePlace.values)
        if (entries.any((e) => e.place == place)) ...[
          GroupHeading(place.title),
          for (final entry in entries)
            if (entry.place == place) _row(entry),
        ],
      if (searching && entries.isEmpty)
        const ListTile(title: Text('Nothing here has that name')),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Help')),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => ListView.builder(
            padding: EdgeInsets.fromLTRB(
              kSpace8,
              kSpace8,
              kSpace8 + listEndInset(box.maxWidth),
              kSpace24,
            ),
            itemCount: rows.length,
            itemBuilder: (context, i) => rows[i],
          ),
        ),
      ),
    );
  }

  Widget _row(Surface entry) {
    final find = Find(entry, entry.label);
    return FindTile(
      find,
      subtitle: switch (find.needs(widget.enabled)) {
        final name? => 'Switch on $name to use it',
        null => null,
      },
      onTap: () => _open(find),
    );
  }
}
