import 'package:material_ui/material_ui.dart';

import 'app_sheet.dart';
import 'constants.dart';

/// Asks for one day on a month calendar. Returns null when cancelled. The one
/// way to pick a date: days as wide as the sheet, easy to hit.
Future<DateTime?> pickDay(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String title = 'Choose a day',
  String confirmLabel = 'Choose',
}) => showAppSheet<DateTime>(
  context,
  isScrollControlled: true,
  builder: (_) => DayPickerSheet(
    initialDate: initialDate,
    firstDate: firstDate,
    lastDate: lastDate,
    title: title,
    confirmLabel: confirmLabel,
  ),
);

// Frame: day_picker
/// The sheet of [pickDay]: a month as wide as the phone, Cancel and Choose.
class DayPickerSheet extends StatefulWidget {
  const DayPickerSheet({
    super.key,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
    required this.title,
    required this.confirmLabel,
  });

  final DateTime initialDate, firstDate, lastDate;
  final String title, confirmLabel;

  @override
  State<DayPickerSheet> createState() => _DayPickerSheetState();
}

class _DayPickerSheetState extends State<DayPickerSheet> {
  late DateTime _day = DateUtils.dateOnly(widget.initialDate);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const size = Size(kMinTapTarget, kMinTapTarget);
    const density = VisualDensity.standard;
    return AppSheet.body(
      title: widget.title,
      // A phone is 360 wide: with gutters a day is under 48.
      edgeToEdge: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Theme(
                data: theme.copyWith(
                  datePickerTheme: theme.datePickerTheme.copyWith(
                    subHeaderForegroundColor:
                        theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                child: CalendarDatePicker(
                  initialDate: _day,
                  firstDate: widget.firstDate,
                  lastDate: widget.lastDate,
                  onDateChanged: (day) => _day = day,
                ),
              ),
            ),
          ),
          const SizedBox(height: kSpace8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: SizedBox(
              width: double.infinity,
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: kSpace8,
                children: [
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: size,
                      visualDensity: density,
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: size,
                      visualDensity: density,
                    ),
                    onPressed: () => Navigator.pop(context, _day),
                    child: Text(widget.confirmLabel),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
