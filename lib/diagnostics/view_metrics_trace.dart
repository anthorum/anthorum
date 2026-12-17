import 'dart:io';
import 'dart:ui' show Display;

import 'package:flutter/widgets.dart';

import 'startup_trace.dart';

/// Logs each view's size and pixel ratio as Dart sees them (a ANTHORUM_STARTUP
/// `view-metrics` line): at the first frame and on the next few metric
/// changes. Desktop only. Compares against the runner's `ANTHORUM_GTK` lines on
/// Linux, where a window drew into its bottom-left quarter.
void startViewMetricsTrace() {
  if (!(Platform.isLinux || Platform.isWindows || Platform.isMacOS)) return;
  final binding = WidgetsBinding.instance;
  final observer = _ViewMetricsObserver();
  binding.addObserver(observer);
  binding.addPostFrameCallback((_) => observer.log('first-frame'));
}

class _ViewMetricsObserver with WidgetsBindingObserver {
  int _left = 20;

  @override
  void didChangeMetrics() => log('metrics-changed');

  void log(String reason) {
    if (_left <= 0) return;
    _left--;
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    for (final view in dispatcher.views) {
      Display? display;
      try {
        display = view.display;
      } catch (_) {
        // A view whose display id the engine never reported throws here.
      }
      startupMark('view-metrics', {
        'reason': reason,
        'view': view.viewId,
        'physicalW': view.physicalSize.width,
        'physicalH': view.physicalSize.height,
        'dpr': view.devicePixelRatio,
        'logicalW': view.physicalSize.width / view.devicePixelRatio,
        'logicalH': view.physicalSize.height / view.devicePixelRatio,
        'displayW': display?.size.width,
        'displayH': display?.size.height,
        'displayDpr': display?.devicePixelRatio,
      });
    }
  }
}
