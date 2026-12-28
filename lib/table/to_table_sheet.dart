// Surface: tables
import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

/// Preview sheet for turning selected lines into a table: separator picker,
/// "First line is header" switch, preview, Insert. Returns the Typst table
/// source, or null when cancelled.
Future<String?> showToTableSheet(BuildContext context, String text) {
  final markdown = markdownTableSource(text) != null;
  var separator = detectTableSeparator(text) ?? (markdown ? '|' : ':');
  var header = markdown;
  return showAppSheet<String>(
    context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final rule = RegExp(r'^:?-{3,}:?$');
        final rows = text
            .replaceAll('\r', '')
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .map((line) => line.replaceFirst(RegExp(r'^[-*] '), ''))
            .map((line) {
              var cells = line
                  .split(separator)
                  .map((cell) => cell.trim())
                  .toList();
              if (separator == '|') {
                if (cells.isNotEmpty && cells.first.isEmpty) {
                  cells = cells.skip(1).toList();
                }
                if (cells.isNotEmpty && cells.last.isEmpty) {
                  cells = cells.take(cells.length - 1).toList();
                }
              }
              return cells;
            })
            .where((row) => !row.every(rule.hasMatch))
            .toList();
        final valid = rows.isNotEmpty && rows.every((row) => row.length >= 2);
        final columns = rows.fold<int>(
          0,
          (max, row) => row.length > max ? row.length : max,
        );
        return AppSheet(
          title: 'To table',
          children: [
            Wrap(
              spacing: kSpace8,
              children: [
                for (final sep in ['|', '\t', ';', ':', ','])
                  ChoiceChip(
                    key: ValueKey('to-table-sep-${sep == '\t' ? 'tab' : sep}'),
                    label: Text(sep == '\t' ? 'Tab' : sep),
                    selected: separator == sep,
                    onSelected: (_) => setState(() => separator = sep),
                  ),
              ],
            ),
            SwitchListTile(
              title: const Text('First line is header'),
              value: header,
              onChanged: (value) => setState(() => header = value),
            ),
            if (columns > 0)
              Table(
                border: TableBorder.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                children: [
                  for (var i = 0; i < rows.length && i < 5; i++)
                    TableRow(
                      children: [
                        for (var j = 0; j < columns; j++)
                          Padding(
                            padding: const EdgeInsets.all(kSpace8),
                            child: Text(
                              j < rows[i].length ? rows[i][j] : '',
                              style: header && i == 0
                                  ? const TextStyle(fontWeight: FontWeight.bold)
                                  : null,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            const SizedBox(height: kSpace16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: kSpace8),
                FilledButton(
                  onPressed: valid
                      ? () => Navigator.pop(
                          context,
                          delimitedTableSource(text, separator, header: header),
                        )
                      : null,
                  child: const Text('Insert'),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}
