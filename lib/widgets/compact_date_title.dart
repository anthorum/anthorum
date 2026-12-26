import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/date_format.dart';

class CompactDateTitle extends StatelessWidget {
  const CompactDateTitle({super.key, required this.day, this.dirty = false});
  final DateTime day;
  final bool dirty;

  @override
  Widget build(BuildContext context) {
    final label = compactHumanDate(day);
    // Another year goes on its own line: the app-bar slot can be ~64 dp, and
    // one line '29 Mar 2023' scaled down to a quarter of its size.
    final year = ' ${day.year}';
    final text = label.endsWith(year)
        ? '${label.substring(0, label.length - year.length)}\n${day.year}'
        : label;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        '$text${dirty ? ' •' : ''}',
        maxLines: 2,
        textAlign: TextAlign.center,
        // Two lines at the small title size fit the bar without shrinking.
        style: identical(text, label)
            ? null
            : Theme.of(context).textTheme.titleSmall,
      ),
    );
  }
}
