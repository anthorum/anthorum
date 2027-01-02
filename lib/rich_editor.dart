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
        Habit,
        habitsIn,
        habitsFence,
        taskCallsIn,
        toggleHabitDay,
        withTaskCalls,
        isMermaidChart,
        mermaidFences,
        mermaidHeader,
        mermaidProblem,
        mermaidTextBoard,
        parseDateWords,
        parseAsciiTree;
import 'package:anthorum_core/values.dart';

import 'controlled_editor.dart';
import 'live/late_keys.dart';
import 'live/live_text.dart'
    show editedValue, letterTakenOut, mergedText, movedValue;
import 'table/to_table_sheet.dart';
import 'processing_jobs.dart';
import 'widgets/failed_article_row.dart';
import 'image_crop.dart';
import 'package:anthorum_ui/ds/day_picker.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'widgets/dock_actions.dart';
import 'widgets/fold_store.dart';
import 'widgets/habit_chart.dart';
import 'widgets/whiteboard_export.dart' show BoardPreview, linkedBoardId;
import 'editor_autocomplete.dart';
import 'rich_editor/divider_painter.dart';
import 'rich_editor/divider_spec.dart';
import 'rich_editor/clipboard_items.dart';
import 'rich_editor/drag_scroll.dart';
import 'rich_editor/editor_choices.dart';
import 'rich_editor/editor_focus.dart';
import 'rich_editor/email_address.dart';
import 'rich_editor/list_lines.dart';
import 'rich_editor/math_syntax.dart';
import 'rich_editor/math_view.dart';
import 'rich_editor/mention_text.dart';
import 'rich_editor/outline_lines.dart';
import 'rich_editor/mermaid_link.dart';
import 'rich_editor/popup_lists.dart';
import 'rich_editor/steady_span.dart';
import 'rich_editor/table_widths.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'widgets/search_reveal.dart';
import 'task_checkbox.dart';
import 'widgets/task_chip_strip.dart';
import 'widgets/task_fields.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'short_command_registry.dart';
import 'package:anthorum_ui/desktop.dart';
import 'typst_brackets.dart';
export 'rich_editor/editor_choices.dart' hide highlightColor;
export 'rich_editor/outline_lines.dart';
export 'widgets/task_fields.dart' show autocompletePopupRect;

export 'editor_autocomplete.dart'
    show
        MentionSuggestion,
        MentionKind,
        AutocompleteTriggerKind,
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
part 'rich_editor/plain_page.dart';

bool shouldUseVirtualPlainEditor(AnthorumEditingController controller) {
  final document = controller.document;
  return (controller.text.length >= 32 * 1024 ||
          document.blocks.length >= 200) &&
      _onlyPlainText(document);
}
