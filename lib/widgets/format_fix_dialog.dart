import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/page_format.dart';

import 'package:anthorum_ui/ds/constants.dart';

/// Shows each fix on one page as before and after; true when the person
/// applies them all.
Future<bool> confirmFormatFixes(
  BuildContext context,
  String path,
  List<PageFormatFinding> findings,
) async {
  final theme = Theme.of(context);
  Widget code(String text, {bool before = false}) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: kSpace4),
    padding: const EdgeInsets.all(kSpace8),
    color: before
        ? theme.colorScheme.errorContainer.withValues(alpha: 0.4)
        : theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
    child: Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        fontFamily: kMonoFontFamily,
        fontFamilyFallback: kMonoFontFallback,
      ),
    ),
  );
  final apply = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(path.split('/').last),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final finding in findings) ...[
              Text('Line ${finding.line}: ${finding.message}'),
              code(finding.original, before: true),
              code(finding.fix!),
              const SizedBox(height: kSpace16),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Fix all'),
        ),
      ],
    ),
  );
  return apply ?? false;
}
