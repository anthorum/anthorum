import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../diagnostics/app_log.dart';
import '../../error_text.dart';
import '../loading.dart';
import 'app_empty_state.dart';

/// Loads something once and shows it: a spinner, then [builder], or an error
/// with Try again. Use it instead of a `FutureBuilder`, which spins for ever
/// when nobody looks at its error.
class LoadView<T> extends StatefulWidget {
  const LoadView({
    super.key,
    required this.load,
    required this.doing,
    required this.builder,
    this.reloadOn,
  });

  final Future<T> Function() load;

  /// What it does, as a verb, for the error: 'open the report'.
  final String doing;
  final Widget Function(BuildContext context, T value) builder;

  /// Loads again when this changes, such as a path or an index revision.
  final Object? reloadOn;

  @override
  State<LoadView<T>> createState() => _LoadViewState<T>();
}

class _LoadViewState<T> extends State<LoadView<T>> {
  /// The latest run; the answer of an older one is dropped.
  var _run = 0;
  Widget Function(BuildContext context)? _show;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(LoadView<T> old) {
    super.didUpdateWidget(old);
    if (old.reloadOn != widget.reloadOn) unawaited(_load());
  }

  Future<void> _load() async {
    final run = ++_run;
    _show = null;
    Widget Function(BuildContext context) show;
    try {
      final value = await widget.load();
      show = (context) => widget.builder(context, value);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record(widget.doing, error, stack));
      show = (_) => AppEmptyState.error(
        title: 'Could not ${widget.doing}',
        hint: errorCause(error) ?? 'Try again.',
        details: '$error',
        primaryAction: FilledButton(
          onPressed: () => setState(() => unawaited(_load())),
          child: const Text('Try again'),
        ),
      );
    }
    if (mounted && run == _run) setState(() => _show = show);
  }

  @override
  Widget build(BuildContext context) =>
      _show?.call(context) ?? const Center(child: LoadingIndicator());
}
