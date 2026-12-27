import 'package:material_ui/material_ui.dart';

/// The zoom of a chart in time: the current step, and a menu with all of them.
class ZoomMenu<T> extends StatelessWidget {
  const ZoomMenu({
    super.key,
    required this.values,
    required this.value,
    required this.labelOf,
    required this.onChanged,
  });

  final List<T> values;
  final T value;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    builder: (context, menu, _) => TextButton.icon(
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      iconAlignment: IconAlignment.end,
      icon: const Icon(Icons.arrow_drop_down),
      label: Text(labelOf(value)),
    ),
    menuChildren: [
      for (final step in values)
        MenuItemButton(
          onPressed: () => onChanged(step),
          child: Text(labelOf(step)),
        ),
    ],
  );
}

/// Keeps a chart's ruler [head] over its [body] when the body moves sideways.
/// Call it once, in `initState`.
void rulerFollows(ScrollController head, ScrollController body) =>
    body.addListener(() {
      if (head.hasClients && head.offset != body.offset) {
        head.jumpTo(body.offset);
      }
    });
