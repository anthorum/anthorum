// Surface: pageViews
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:anthorum_core/anthorum_core.dart' show Annotation;

import '../rich_editor.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_icons.dart';

// Frame: reading_review
class ReadingMode extends StatefulWidget {
  /// Every article has a state of its own: its place in the text, its rating.
  ReadingMode({
    Key? key,
    required this.source,
    required this.path,
    required this.fontScale,
    required this.nightMode,
    required this.onExit,
    required this.onPreferencesChanged,
    required this.onProgress,
    this.title = 'Read',
    this.onNext,
    this.initialProgress = 0,
    this.canRate = false,
    this.onRate,
    this.imageResolver,
    this.resolveKind,
    this.onAtomTap,
    this.revealQuery,
    this.revealOffset,
    this.annotations = const [],
    this.selectionActions = const [],
    this.onReview,
    this.reviewOpen = 0,
  }) : super(key: key ?? ValueKey(path));

  /// Review annotations drawn as highlights.
  final List<Annotation> annotations;

  /// Selection-menu entries: Highlight, Comment, Tag, Entity.
  final List<ReadSelectionAction> selectionActions;

  /// Opens the review sheet (RT.4); the app bar shows a Review button with
  /// [reviewOpen] (unresolved marks) when set.
  final VoidCallback? onReview;
  final int reviewOpen;

  final String source;
  final String? path;
  final Future<Uint8List?> Function(String path)? imageResolver;
  final String? Function(String target)? resolveKind;
  final ValueChanged<String>? onAtomTap;
  final String? revealQuery;
  final int? revealOffset;
  final double fontScale;
  final bool nightMode;
  final VoidCallback onExit;
  final Future<void> Function(double fontScale, bool nightMode)
  onPreferencesChanged;
  final Future<void> Function(String path, double progress) onProgress;

  /// In a book: which chapter this is.
  final String title;

  /// Opens the next chapter; offered at the end of this one.
  final VoidCallback? onNext;

  /// Scroll fraction to resume at (0 = start from the top).
  final double initialProgress;

  /// When true, over-scrolling twice at the end offers the rating sheet.
  final bool canRate;

  /// Receives the chosen rating: '1'..'5' or 'shit'.
  final Future<void> Function(String value)? onRate;

  @override
  State<ReadingMode> createState() => _ReadingModeState();
}

class _ReadingModeState extends State<ReadingMode> {
  final scrollController = ScrollController();

  /// The Reading settings menu. It pushes no route, so system Back would
  /// reach the [PopScope] below and leave the reader (AU.14).
  final _settingsMenu = MenuController();
  final progress = ValueNotifier<double>(0);
  late double fontScale = widget.fontScale.clamp(0.8, 2).toDouble();
  late bool nightMode = widget.nightMode;
  bool fullscreen = false;
  DateTime? _lastOverscroll;
  bool _ratingSheetOpen = false;
  TextRange? _revealRange;
  Timer? _revealTimer;

  /// A phone can end the app without closing this screen: the place is kept as
  /// soon as the app goes out of sight.
  late final _lifecycle = AppLifecycleListener(onHide: _keepPlace);
  double? _kept;

  void _keepPlace() {
    final path = widget.path;
    if (path == null || progress.value == _kept) return;
    final value = progress.value;
    unawaited(widget.onProgress(path, value).then((_) {
      _kept = value;
    }).catchError((_) {}));
  }

  @override
  void initState() {
    super.initState();
    _lifecycle;
    scrollController.addListener(_updateProgress);
    _startReveal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.initialProgress > 0 &&
          scrollController.hasClients) {
        final max = scrollController.position.maxScrollExtent;
        scrollController.jumpTo(
          (widget.initialProgress * max).clamp(0, max).toDouble(),
        );
      }
      _updateProgress();
    });
  }

  void _startReveal() {
    _revealTimer?.cancel();
    _revealRange = null;
    final query = widget.revealQuery;
    if (query == null) return;
    final controller = AnthorumEditingController(
      source: widget.source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    _revealRange = controller.searchRevealRange(
      query,
      preferredOffset: widget.revealOffset,
    );
    controller.dispose();
    if (_revealRange == null) return;
    _revealTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _revealRange = null);
    });
  }

  @override
  void didUpdateWidget(covariant ReadingMode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != oldWidget.source ||
        widget.revealQuery != oldWidget.revealQuery ||
        widget.revealOffset != oldWidget.revealOffset) {
      setState(_startReveal);
    }
  }

  void _onRevealPosition(double globalY) {
    if (_revealRange == null || !scrollController.hasClients) return;
    final render = context.findRenderObject();
    final viewportTop = render is RenderBox
        ? render.localToGlobal(Offset.zero).dy
        : 0.0;
    final target = viewportTop + MediaQuery.sizeOf(context).height / 3;
    final max = scrollController.position.maxScrollExtent;
    scrollController.jumpTo(
      (scrollController.offset + globalY - target).clamp(0, max).toDouble(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _keepPlace();
    scrollController
      ..removeListener(_updateProgress)
      ..dispose();
    _revealTimer?.cancel();
    progress.dispose();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _updateProgress() {
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    final value = position.maxScrollExtent == 0
        ? 1.0
        : (position.pixels / position.maxScrollExtent).clamp(0, 1).toDouble();
    if ((progress.value - value).abs() > 0.001) progress.value = value;
  }

  /// Two distinct over-scroll pulls at the end of the document open the
  /// rating sheet. Clamping physics (Android) reports OverscrollNotification;
  /// bouncing physics (iOS/macOS) instead lets pixels exceed maxScrollExtent.
  /// Events inside one drag arrive every frame, so a gap above 300ms means a
  /// new pull; a pull more than 4s after the last re-arms instead of
  /// triggering.
  bool _onScrollNotification(ScrollNotification notification) {
    if (!widget.canRate || widget.onRate == null || _ratingSheetOpen) {
      return false;
    }
    final overscrolled = switch (notification) {
      OverscrollNotification(:final overscroll, :final metrics) =>
        overscroll > 0 && metrics.pixels >= metrics.maxScrollExtent,
      ScrollUpdateNotification(:final metrics) =>
        metrics.pixels > metrics.maxScrollExtent + 24,
      _ => false,
    };
    if (!overscrolled) return false;
    final now = DateTime.now();
    final last = _lastOverscroll;
    _lastOverscroll = now;
    if (last == null) return false;
    final gap = now.difference(last);
    if (gap < const Duration(milliseconds: 300) ||
        gap > const Duration(seconds: 4)) {
      return false;
    }
    unawaited(_showRatingSheet());
    return false;
  }

  Future<void> _showRatingSheet() async {
    // Stays true after a rating: `canRate` comes from the index, which can
    // lag the write by seconds on a large vault (A24, W62.F1).
    setState(() => _ratingSheetOpen = true);
    final value = await showAppSheet<String>(
      context,
      builder: (context) {
        // Lives outside StatefulBuilder's `builder` callback (which reruns,
        // and would otherwise reset a variable declared inside it) so the
        // pressed star survives the rebuild that paints its fill.
        var pressedStars = 0;
        return StatefulBuilder(
          builder: (context, setSheetState) => AppSheet(
            title: 'Rate this article',
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var stars = 1; stars <= 5; stars++)
                    IconButton(
                      key: Key('rate-$stars'),
                      iconSize: 36,
                      tooltip: '$stars star${stars == 1 ? '' : 's'}',
                      onPressed: () {
                        setSheetState(() => pressedStars = stars);
                        Navigator.pop(context, '$stars');
                      },
                      icon: Icon(
                        stars <= pressedStars ? Icons.star : Icons.star_border,
                      ),
                    ),
                ],
              ),
              const Divider(height: 24),
              // The caller records the source URL and deletes the article on
              // 'shit'; keep the returned value literal for that branch.
              TextButton.icon(
                key: const Key('rate-shit'),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(context, 'shit'),
                icon: const Icon(AppIcons.delete),
                label: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Junk'),
                    Text(
                      'Delete and never fetch this source again',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: kSpace8),
            ],
          ),
        );
      },
    );
    if (value == null) {
      // Dismissed without rating — allow another double-pull later.
      if (mounted) setState(() => _ratingSheetOpen = false);
      _lastOverscroll = null;
      return;
    }
    await widget.onRate?.call(value);
  }

  void _setFontScale(double value) {
    final next = (value.clamp(0.8, 2) * 10).round() / 10;
    if (next == fontScale) return;
    final position = scrollController.hasClients
        ? scrollController.position
        : null;
    final fraction = position != null && position.maxScrollExtent > 0
        ? position.pixels / position.maxScrollExtent
        : 0.0;
    setState(() => fontScale = next);
    _persistPreferences();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      final max = scrollController.position.maxScrollExtent;
      scrollController.jumpTo((fraction * max).clamp(0, max).toDouble());
      _updateProgress();
    });
  }

  void _setNightMode(bool value) {
    setState(() => nightMode = value);
    _persistPreferences();
  }

  void _persistPreferences() => unawaited(
    widget.onPreferencesChanged(fontScale, nightMode).catchError((_) {}),
  );

  Future<void> _setFullscreen(bool value) async {
    setState(() => fullscreen = value);
    try {
      await SystemChrome.setEnabledSystemUIMode(
        value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    } catch (_) {
      if (mounted) setState(() => fullscreen = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final readingTheme = nightMode
        ? ThemeData(
            useMaterial3: true,
            // Night mode reuses the app's own dark scheme rather than
            // re-seeding one, so a brand change can't leave this surface
            // behind (see constants.dart).
            colorScheme: anthorumColorScheme(Brightness.dark),
          )
        : Theme.of(context);
    final iconBrightness = nightMode ? Brightness.light : Brightness.dark;

    return Theme(
      data: readingTheme,
      child: Builder(
        builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarBrightness: nightMode ? Brightness.dark : Brightness.light,
            statusBarIconBrightness: iconBrightness,
            systemNavigationBarColor: Theme.of(context).colorScheme.surface,
            systemNavigationBarIconBrightness: iconBrightness,
          ),
          child: PopScope<void>(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_settingsMenu.isOpen) {
                _settingsMenu.close();
                return;
              }
              widget.onExit();
            },
            child: Scaffold(
              appBar: AppBar(
                leading: BackButton(onPressed: widget.onExit),
                title: Text(widget.title),
                actions: [
                  if (widget.onReview != null)
                    IconButton(
                      key: const Key('reading-review'),
                      tooltip: 'Review',
                      onPressed: widget.onReview,
                      icon: Badge(
                        isLabelVisible: widget.reviewOpen > 0,
                        label: Text('${widget.reviewOpen}'),
                        child: const Icon(Icons.rate_review_outlined),
                      ),
                    ),
                ],
              ),
              backgroundColor: Theme.of(context).colorScheme.surface,
              body: SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    NotificationListener<ScrollMetricsNotification>(
                      onNotification: (_) {
                        _updateProgress();
                        return false;
                      },
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _onScrollNotification,
                        child: SingleChildScrollView(
                          key: const Key('reading-scroll'),
                          controller: scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(
                            kEditorInset,
                            64,
                            kEditorInset,
                            kFabClearance,
                          ),
                          child: MediaQuery(
                            data: MediaQuery.of(context).copyWith(
                              textScaler: _ReadingTextScaler(
                                MediaQuery.textScalerOf(context),
                                fontScale,
                              ),
                            ),
                            child: AnthorumReadView(
                              key: const Key('reading-document'),
                              source: widget.source,
                              foldScope: widget.path,
                              imageResolver: widget.imageResolver,
                              resolveKind: widget.resolveKind,
                              onAtomTap: widget.onAtomTap,
                              revealRange: _revealRange,
                              onRevealPosition: _onRevealPosition,
                              annotations: widget.annotations,
                              selectionActions: widget.selectionActions,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 8,
                      top: 4,
                      child: MenuAnchor(
                        controller: _settingsMenu,
                        menuChildren: [
                          SizedBox(
                            width: 260,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    kSpace12,
                                    kSpace8,
                                    kSpace12,
                                    kSpace4,
                                  ),
                                  child: Row(
                                    children: [
                                      IconButton(
                                        key: const Key('reading-font-smaller'),
                                        tooltip: 'Decrease font size',
                                        onPressed: fontScale > 0.8
                                            ? () =>
                                                  _setFontScale(fontScale - 0.1)
                                            : null,
                                        icon: const Icon(Icons.remove),
                                      ),
                                      Expanded(
                                        child: Text(
                                          '${(fontScale * 100).round()}%',
                                          key: const Key('reading-font-scale'),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                      IconButton(
                                        key: const Key('reading-font-larger'),
                                        tooltip: 'Increase font size',
                                        onPressed: fontScale < 2
                                            ? () =>
                                                  _setFontScale(fontScale + 0.1)
                                            : null,
                                        icon: const Icon(Icons.add),
                                      ),
                                    ],
                                  ),
                                ),
                                SwitchListTile(
                                  key: const Key('reading-night-mode'),
                                  dense: true,
                                  secondary: const Icon(
                                    Icons.dark_mode_outlined,
                                  ),
                                  title: const Text('Night mode'),
                                  value: nightMode,
                                  onChanged: _setNightMode,
                                ),
                                SwitchListTile(
                                  key: const Key('reading-fullscreen'),
                                  dense: true,
                                  secondary: const Icon(Icons.fullscreen),
                                  title: const Text('Fullscreen'),
                                  value: fullscreen,
                                  onChanged: (value) =>
                                      unawaited(_setFullscreen(value)),
                                ),
                              ],
                            ),
                          ),
                        ],
                        builder: (context, controller, _) =>
                            IconButton.filledTonal(
                              tooltip: 'Reading settings',
                              onPressed: () => controller.isOpen
                                  ? controller.close()
                                  : controller.open(),
                              icon: const Icon(Icons.text_fields),
                            ),
                      ),
                    ),
                    // Desktop mouse wheels clamp at the end without any
                    // overscroll signal, so the pull gesture never fires
                    // there — a visible button covers every input method.
                    if (widget.canRate &&
                        widget.onRate != null &&
                        !_ratingSheetOpen)
                      Positioned(
                        right: 16,
                        bottom: 24,
                        child: ValueListenableBuilder<double>(
                          valueListenable: progress,
                          builder: (_, value, _) => value < 0.98
                              ? const SizedBox.shrink()
                              : FloatingActionButton.extended(
                                  key: const Key('reading-rate'),
                                  onPressed: () =>
                                      unawaited(_showRatingSheet()),
                                  icon: const Icon(Icons.star_border),
                                  label: const Text('Rate'),
                                ),
                        ),
                      ),
                    if (widget.onNext != null)
                      Positioned(
                        right: 16,
                        bottom: 24,
                        child: ValueListenableBuilder<double>(
                          valueListenable: progress,
                          builder: (_, value, _) => value < 0.98
                              ? const SizedBox.shrink()
                              : FloatingActionButton.extended(
                                  key: const Key('reading-next'),
                                  onPressed: widget.onNext,
                                  icon: const Icon(Icons.arrow_forward),
                                  label: const Text('Next chapter'),
                                ),
                        ),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ValueListenableBuilder<double>(
                        valueListenable: progress,
                        builder: (_, value, _) => LinearProgressIndicator(
                          key: const Key('reading-progress'),
                          value: value,
                          minHeight: 3,
                          semanticsLabel: 'Reading progress',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReadingTextScaler extends TextScaler {
  const _ReadingTextScaler(this.base, this.factor);

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize * factor);

  @override
  double get textScaleFactor => scale(1);

  @override
  bool operator ==(Object other) =>
      other is _ReadingTextScaler &&
      other.base == base &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
