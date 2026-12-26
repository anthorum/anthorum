import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, listEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderEditable, RenderParagraph;
import 'package:flutter/services.dart';
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/table.dart'
    show TypstGroup, loadTypstTable, typstCellText;
import 'package:anthorum_core/anthorum_core.dart'
    show
        Annotation,
        AnnotationKind,
        anchorAnnotation,
        MermaidParseError,
        VaultStorage,
        boardLinkLine,
        boardPath,
        Habit,
        habitOf,
        habitsFence,
        toggleHabitDay,
        linkBoardUnderFence,
        isMermaidChart,
        mermaidFences,
        mermaidHeader,
        mermaidProblem,
        mermaidTextBoard,
        parseDateWords,
        parseAsciiTree,
        writeBoard;
import 'package:anthorum_core/values.dart';

import 'controlled_editor.dart';
import 'live/live_text.dart' show mergedText, movedValue;
import 'table/to_table_sheet.dart';
import 'processing_jobs.dart';
import 'widgets/failed_article_row.dart';
import 'image_crop.dart';
import 'widgets/app_icons.dart';
import 'widgets/constants.dart';
import 'date_format.dart';
import 'widgets/fold_store.dart';
import 'widgets/habit_chart.dart';
import 'widgets/whiteboard_export.dart' show BoardPreview, linkedBoardId;
import 'editor_autocomplete.dart';
import 'rich_editor/divider_spec.dart';
import 'rich_editor/math_syntax.dart';
import 'rich_editor/math_view.dart';
import 'widgets/loading.dart';
import 'widgets/search_reveal.dart';
import 'widgets/task_checkbox.dart';
import 'widgets/task_chip_strip.dart';
import 'widgets/task_fields.dart';
import 'widgets/snack.dart';
import 'diagnostics/app_log.dart';
import 'short_command_registry.dart';
import 'desktop.dart';
import 'typst_brackets.dart';
export 'widgets/task_fields.dart' show autocompletePopupRect;

export 'editor_autocomplete.dart'
    show
        MentionSuggestion,
        MentionKind,
        AutocompleteTriggerKind,
        mentionScore,
        mentionSubtitle;

part 'rich_editor/document_model.dart';
part 'rich_editor/outline.dart';
part 'rich_editor/editing_controller.dart';
part 'rich_editor/editor_widgets.dart';
part 'rich_editor/editor_popup.dart';
part 'rich_editor/editor_embeds.dart';
part 'rich_editor/editor_parse.dart';
part 'rich_editor/editor_serialize.dart';
part 'rich_editor/editor_spans.dart';
part 'rich_editor/window_controller.dart';

bool shouldUseVirtualPlainEditor(AnthorumEditingController controller) {
  final document = controller.document;
  return (controller.text.length >= 32 * 1024 ||
          document.blocks.length >= 200) &&
      document.blocks.every(
        (block) =>
            block.style == AnthorumBlockStyle.paragraph &&
            block.parts.length == 1 &&
            !block.parts.single.isAtom,
      );
}
