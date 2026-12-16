import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/constants.dart';

void main() {
  testWidgets('design tokens match the app theme', (tester) async {
    late TextTheme captured;
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Builder(
          builder: (context) {
            captured = Theme.of(context).textTheme;
            return const SizedBox();
          },
        ),
      ),
    );
    final tokens = <String, Object>{
      r'$schema': 'tylog-tokens/1',
      'palette': _palette(),
      'type': _type(captured),
      'spacing': <String, Object>{
        's4': _number(kSpace4),
        's8': _number(kSpace8),
        's12': _number(kSpace12),
        's16': _number(kSpace16),
        's24': _number(kSpace24),
        'editorInset': _number(kEditorInset),
      },
      'radius': <String, Object>{
        'small': _number(kRadiusSmall),
        'medium': _number(kRadiusMedium),
        'large': _number(kRadiusLarge),
      },
      'icon': <String, Object>{
        'inline': _number(kIconInline),
        'dense': _number(kIconDense),
        'small': _number(kIconSmall),
        'base': _number(kIcon),
        'large': _number(kIconLarge),
      },
      'size': <String, Object>{'minTapTarget': _number(kMinTapTarget)},
    };
    final text = '${const JsonEncoder.withIndent('  ').convert(tokens)}\n';
    final file = File('design/tokens/tokens.json');
    const reason = 'edit design/tokens/tokens.json, then run '
        'dart run tool/design_tokens_gen.dart';

    expect(file.existsSync(), isTrue, reason: reason);
    expect(file.readAsStringSync(), text, reason: reason);
  });
}

Map<String, Object> _palette() {
  final light = anthorumTheme(Brightness.light).colorScheme;
  final dark = anthorumTheme(Brightness.dark).colorScheme;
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
  final palette = <String, Object>{};
  for (final entry in roles.entries) {
    palette[entry.key] = <String, String>{
      'light': _hex(entry.value(light)),
      'dark': _hex(entry.value(dark)),
    };
  }
  palette['warning'] = <String, String>{
    'light': _hex(warningColor(light)),
    'dark': _hex(warningColor(dark)),
  };
  return palette;
}

Map<String, Object> _type(TextTheme theme) {
  final styles = <String, TextStyle?>{
    'displayLarge': theme.displayLarge,
    'displayMedium': theme.displayMedium,
    'displaySmall': theme.displaySmall,
    'headlineLarge': theme.headlineLarge,
    'headlineMedium': theme.headlineMedium,
    'headlineSmall': theme.headlineSmall,
    'titleLarge': theme.titleLarge,
    'titleMedium': theme.titleMedium,
    'titleSmall': theme.titleSmall,
    'bodyLarge': theme.bodyLarge,
    'bodyMedium': theme.bodyMedium,
    'bodySmall': theme.bodySmall,
    'labelLarge': theme.labelLarge,
    'labelMedium': theme.labelMedium,
    'labelSmall': theme.labelSmall,
  };
  final result = <String, Object>{};
  for (final entry in styles.entries) {
    final style = entry.value!;
    final values = <String, Object>{};
    if (style.fontSize != null) values['size'] = _number(style.fontSize!);
    if (style.fontWeight != null) values['weight'] = style.fontWeight!.value;
    if (style.height != null) values['height'] = _rounded(style.height!);
    if (style.letterSpacing != null) {
      values['letterSpacing'] = _rounded(style.letterSpacing!);
    }
    result[entry.key] = values;
  }
  return result;
}

String _hex(Color color) {
  final value = color.toARGB32();
  final alpha = (value >> 24) & 0xFF;
  final red = (value >> 16) & 0xFF;
  final green = (value >> 8) & 0xFF;
  final blue = value & 0xFF;
  final channels = [red, green, blue];
  if (alpha != 0xFF) channels.add(alpha);
  return '#${channels.map((channel) => channel.toRadixString(16).padLeft(2, '0').toUpperCase()).join()}';
}

num _number(double value) =>
    value == value.roundToDouble() ? value.toInt() : value;

num _rounded(double value) => _number((value * 100).round() / 100);
