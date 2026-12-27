import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'pdf_extraction.dart';

/// [text] with the PDF's wrapped lines joined into paragraphs, same length so
/// a selection's offsets still point into [text]. A newline stays at a blank
/// line, after a short line (a heading), before a list item, and between
/// sentences; a word split by a hyphen joins with a zero-width space.
String reflowPageText(String text) {
  final lines = text.split('\n');
  final lengths = [
    for (final line in lines)
      if (line.trim().isNotEmpty) line.trim().length,
  ]..sort();
  if (lengths.isEmpty) return text;
  final typical = lengths[lengths.length ~/ 2];
  final out = StringBuffer(lines.first);
  for (var i = 1; i < lines.length; i++) {
    final before = lines[i - 1].trimRight();
    final after = lines[i].trimLeft();
    final keep =
        before.isEmpty ||
        after.isEmpty ||
        before.length < typical * 0.6 ||
        RegExp(r'^([-•*▪◦–]|\d+[.)]|[a-z][.)])\s').hasMatch(after) ||
        (RegExp(r'[.!?:]$').hasMatch(before) &&
            RegExp(r'^[A-ZА-ЯЁ]').hasMatch(after));
    out
      ..write(
        keep
            ? '\n'
            : before.endsWith('-') && RegExp(r'^[a-zа-яё]').hasMatch(after)
            ? '\u200B'
            : ' ',
      )
      ..write(lines[i]);
  }
  return out.toString();
}

class PdfTextView extends StatefulWidget {
  const PdfTextView({
    super.key,
    required this.page,
    this.onSaveSelection,
    this.pageLabel,
    this.onPrevious,
    this.onNext,
  });

  final PdfTextPage page;

  /// Null when nothing can be saved here, as in a PDF opened from a page.
  final ValueChanged<({int start, int end})>? onSaveSelection;

  /// Where the reader is, e.g. "p. 2 of 8".
  final String? pageLabel;

  /// Null disables the button (first or last page).
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<PdfTextView> createState() => _PdfTextViewState();
}

class _PdfTextViewState extends State<PdfTextView> {
  TextSelection? _selection;

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final hasSelection = selection != null && !selection.isCollapsed;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: SelectableText(
              reflowPageText(widget.page.text),
              style: Theme.of(context).textTheme.bodyMedium,
              onSelectionChanged: (value, _) =>
                  setState(() => _selection = value),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(kSpace8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous page',
                icon: const Icon(Icons.chevron_left),
                onPressed: widget.onPrevious,
              ),
              // One under the other where large text leaves no room.
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.pageLabel case final label?) Text(label),
                    OutlinedButton(
                      onPressed: hasSelection && widget.onSaveSelection != null
                          ? () {
                              final selected = _selection!;
                              widget.onSaveSelection!((
                                start: selected.start,
                                end: selected.end,
                              ));
                            }
                          : null,
                      child: const Text('Save highlight'),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Next page',
                icon: const Icon(Icons.chevron_right),
                onPressed: widget.onNext,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
