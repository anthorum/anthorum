import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';

import '../../tool/design_tokens_gen.dart';

void main() {
  final tokens =
      (jsonDecode(File('design/tokens/tokens.json').readAsStringSync()) as Map)
          .cast<String, Object?>();
  final palette = (tokens['palette'] as Map).cast<String, Object?>();
  final spacing = (tokens['spacing'] as Map).cast<String, Object?>();
  final radius = (tokens['radius'] as Map).cast<String, Object?>();
  final icon = (tokens['icon'] as Map).cast<String, Object?>();
  final size = (tokens['size'] as Map).cast<String, Object?>();

  test('checked-in tokens.g.dart is generated from tokens.json', () {
    final file = File('packages/anthorum_ui/lib/ds/tokens.g.dart');
    expect(
      file.existsSync(),
      isTrue,
      reason: 'run dart run tool/design_tokens_gen.dart',
    );
    expect(
      generateTokensDart(tokens),
      file.readAsStringSync(),
      reason: 'run dart run tool/design_tokens_gen.dart',
    );
  });

  test('theme palette and warning color match tokens.json', () {
    final roles = <String, Color Function(ColorScheme)>{
      'primary': (scheme) => scheme.primary,
      'onPrimary': (scheme) => scheme.onPrimary,
      'primaryContainer': (scheme) => scheme.primaryContainer,
      'onPrimaryContainer': (scheme) => scheme.onPrimaryContainer,
      'secondary': (scheme) => scheme.secondary,
      'onSecondary': (scheme) => scheme.onSecondary,
      'secondaryContainer': (scheme) => scheme.secondaryContainer,
      'onSecondaryContainer': (scheme) => scheme.onSecondaryContainer,
      'tertiary': (scheme) => scheme.tertiary,
      'onTertiary': (scheme) => scheme.onTertiary,
      'tertiaryContainer': (scheme) => scheme.tertiaryContainer,
      'onTertiaryContainer': (scheme) => scheme.onTertiaryContainer,
      'error': (scheme) => scheme.error,
      'onError': (scheme) => scheme.onError,
      'errorContainer': (scheme) => scheme.errorContainer,
      'onErrorContainer': (scheme) => scheme.onErrorContainer,
      'surface': (scheme) => scheme.surface,
      'onSurface': (scheme) => scheme.onSurface,
      'onSurfaceVariant': (scheme) => scheme.onSurfaceVariant,
      'surfaceContainerLowest': (scheme) => scheme.surfaceContainerLowest,
      'surfaceContainerLow': (scheme) => scheme.surfaceContainerLow,
      'surfaceContainer': (scheme) => scheme.surfaceContainer,
      'surfaceContainerHigh': (scheme) => scheme.surfaceContainerHigh,
      'surfaceContainerHighest': (scheme) => scheme.surfaceContainerHighest,
      'outline': (scheme) => scheme.outline,
      'outlineVariant': (scheme) => scheme.outlineVariant,
      'inverseSurface': (scheme) => scheme.inverseSurface,
      'onInverseSurface': (scheme) => scheme.onInverseSurface,
      'inversePrimary': (scheme) => scheme.inversePrimary,
      'scrim': (scheme) => scheme.scrim,
      'shadow': (scheme) => scheme.shadow,
    };

    for (final brightness in [Brightness.light, Brightness.dark]) {
      final name = brightness == Brightness.light ? 'light' : 'dark';
      final scheme = anthorumColorScheme(brightness);
      for (final role in roles.entries) {
        if (role.key == 'warning') continue;
        final value = (palette[role.key] as Map)[name] as String;
        expect(
          role.value(scheme).toARGB32(),
          int.parse('FF${value.substring(1)}', radix: 16),
          reason: '$name ${role.key}',
        );
      }
      final warning = (palette['warning'] as Map)[name] as String;
      expect(
        warningColor(scheme).toARGB32(),
        int.parse('FF${warning.substring(1)}', radix: 16),
        reason: '$name warning',
      );
    }
  });

  test('numeric theme constants match tokens.json', () {
    expect(kSpace4, spacing['s4']);
    expect(kSpace8, spacing['s8']);
    expect(kSpace12, spacing['s12']);
    expect(kSpace16, spacing['s16']);
    expect(kSpace24, spacing['s24']);
    expect(kEditorInset, spacing['editorInset']);
    expect(kRadiusSmall, radius['small']);
    expect(kRadiusMedium, radius['medium']);
    expect(kRadiusLarge, radius['large']);
    expect(kIconInline, icon['inline']);
    expect(kIconDense, icon['dense']);
    expect(kIconSmall, icon['small']);
    expect(kIconLarge, icon['large']);
    expect(kIcon, icon['base']);
    expect(kMinTapTarget, size['minTapTarget']);
  });

  test('constants imports generated tokens and defines no spacing tokens', () {
    final source = File(
      'packages/anthorum_ui/lib/ds/constants.dart',
    ).readAsStringSync();
    expect(source.split('\n'), contains("part 'tokens.g.dart';"));
    expect(
      RegExp(r'^const kSpace\d+ =', multiLine: true).hasMatch(source),
      isFalse,
    );
  });
}
