import 'package:anthorum_ui/ds/ds.dart';
import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart';

/// What Preview shows in place of a page that can't be drawn.
class PageError extends StatelessWidget {
  const PageError({super.key, required this.error, required this.onExplain});

  final String error;
  final VoidCallback onExplain;

  @override
  Widget build(BuildContext context) {
    final plain = plainTypstError(error);
    return Padding(
      padding: const EdgeInsets.all(kSpace16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              plain ??
                  'This page cannot be shown: something in its text is '
                      'not valid. Explain error shows where.',
            ),
            if (plain == null)
              FilledButton.tonalIcon(
                onPressed: onExplain,
                icon: const Icon(Icons.help_outline),
                label: const Text('Explain error'),
              ),
          ],
        ),
      ),
    );
  }
}
