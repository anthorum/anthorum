// Surface: moreIncoming
import 'package:anthorum_core/models.dart' show NoteRef;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

/// The parts of [IncomingScreen], in the order they are shown.
enum IncomingPart {
  asks('Asks you'),
  did('Did by itself'),
  remembers('Remembers');

  const IncomingPart(this.label);
  final String label;
}

/// The name of the route of [IncomingScreen].
const kIncomingRoute = 'incoming';

/// Whether any page came in by an import, which marks each one it writes.
bool hasImportedPages(Iterable<NoteRef> notes) =>
    notes.any((note) => note.properties.containsKey('import_sha256'));

// Frame: incoming_asks
/// The one place where the app talks to a person: what waits for an answer,
/// what it did by itself and what it remembers. Each part is a sliver of its
/// own, so all three can also stand under one another.
class IncomingScreen extends StatefulWidget {
  const IncomingScreen({
    super.key,
    this.start = IncomingPart.asks,
    required this.waiting,
    required this.part,
    required this.actions,
    this.onShown,
    this.onRefresh,
  });

  final IncomingPart start;

  /// How many questions wait.
  final ValueNotifier<int> waiting;

  /// The sliver of one part.
  final Widget Function(BuildContext context, IncomingPart part) part;

  /// The buttons in the app bar while a part shows.
  final List<Widget> Function(BuildContext context, IncomingPart part) actions;

  final ValueChanged<IncomingPart>? onShown;
  final Future<void> Function()? onRefresh;

  @override
  State<IncomingScreen> createState() => _IncomingScreenState();
}

class _IncomingScreenState extends State<IncomingScreen> {
  late var _part = widget.start;

  void _show(IncomingPart part) {
    if (part == _part) return;
    setState(() => _part = part);
    widget.onShown?.call(part);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Incoming'),
      actions: widget.actions(context, _part),
    ),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace4,
            ),
            child: SizedBox(
              width: double.infinity,
              child: ValueListenableBuilder(
                valueListenable: widget.waiting,
                builder: (context, waiting, _) => Wrap(
                  spacing: kSpace8,
                  children: [
                    for (final part in IncomingPart.values)
                      _PartButton(
                        key: ValueKey('incoming-${part.name}'),
                        label: part == IncomingPart.asks && waiting > 0
                            ? '${part.label} $waiting'
                            : part.label,
                        selected: part == _part,
                        onTap: () => _show(part),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kListMaxWidth),
                child: RefreshIndicator(
                  onRefresh: widget.onRefresh ?? () async {},
                  notificationPredicate: (notification) =>
                      _part == IncomingPart.did &&
                      widget.onRefresh != null &&
                      defaultScrollNotificationPredicate(notification),
                  child: CustomScrollView(
                    // Each part starts at its own top.
                    key: ValueKey('incoming-scroll-${_part.name}'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      widget.part(context, _part),
                      const SliverPadding(
                        padding: EdgeInsets.only(bottom: kSpace16),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// One of the three buttons; the shown part is filled.
class _PartButton extends StatelessWidget {
  const _PartButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.symmetric(horizontal: kSpace12);
    return Semantics(
      selected: selected,
      child: selected
          ? FilledButton(
              style: FilledButton.styleFrom(padding: padding),
              onPressed: onTap,
              child: Text(label),
            )
          : OutlinedButton(
              style: OutlinedButton.styleFrom(padding: padding),
              onPressed: onTap,
              child: Text(label),
            ),
    );
  }
}

/// A question that opens something else: [title], what it means, one button.
class AskCard extends StatelessWidget {
  const AskCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.button,
    required this.onTap,
  });
  final String title, subtitle, button;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(
        horizontal: kSpace12,
        vertical: kSpace4,
      ),
      child: Padding(
        padding: const EdgeInsets.all(kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(onPressed: onTap, child: Text(button)),
            ),
          ],
        ),
      ),
    );
  }
}
