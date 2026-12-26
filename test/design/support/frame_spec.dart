import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart' show Brightness;

/// The FigCraft spec of [frame].
Map<String, Object?> frameSpec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

/// Texts of [frame] that design/screens.json lets differ.
Set<String> knownDrift(String frame) =>
    ((((jsonDecode(File('design/screens.json').readAsStringSync())
                            as Map)['frames']
                        as Map)[frame]
                    as Map)['knownDrift']
                as List? ??
            const [])
        .cast<String>()
        .toSet();
