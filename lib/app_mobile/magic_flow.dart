import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show partOfTargets, partOfValue, partOfWritesLinks;
import 'package:anthorum_core/table.dart'
    show ColumnType, TableColumn, linkAdded;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart';
import '../database/anthorum_database.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/note_picker_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../entity_kinds.dart';
import '../metadata_lines.dart';
import 'package:anthorum_core/models.dart';
import '../project_file_guard.dart';
import '../rich_editor.dart';
import '../rich_editor/block_palette.dart';
import '../rich_editor/block_write.dart';
import '../scanner.dart';
import '../table/create_table.dart';
import '../table/csv_row_counts.dart';
import 'package:anthorum_ui/table/record_peek.dart' show PickRelation;
import 'package:anthorum_ui/ds/day_picker.dart';
import '../table/table_entry.dart';
import '../table/to_table_sheet.dart';
import '../table/typed_property.dart';
import '../thesis/draft_notes.dart';
import '../vault_registry.dart';
import '../widgets/kind_icon_picker.dart';
import '../widgets/link_part_sheet.dart';
import 'home_flow.dart';
import 'note_text.dart';

/// What [MagicFlow] needs from the home screen besides [HomeHost].
abstract interface class MagicHost implements HomeHost {
  /// The pages opened last, newest first.
  List<String> recentPaths();

  Future<String?> chooseCitation();

  Future<void> createReport();

  CsvRowCounts get csvRowCounts;

  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry);

  Widget dialogField(
    TextEditingController controller, {
    required String label,
    String? hint,
    String? helper,
    bool autofocus,
    bool obscureText,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    List<String>? autofillHints,
    void Function(String)? onChanged,
    void Function(String)? onSubmitted,
    bool plain,
  });

  Future<void> insertAttachment({bool photo});

  Future<void> insertAudio();

  void loadSource(String source);

  String get mode;

  Future<bool> mutateNoteHeader(
    NoteRef note,
    String Function(String) transform,
  );

  ({Map<String, Uint8List> files, String mainRel, String path, String rel})?
  get projectPreview;

  void queueAutosave();

  AnthorumEditingController get richController;

  Future<void> saveLinksAsArticles();

  TextEditingController get sourceController;
}

/// The Magic menu: makes pages, people and blocks, and asks for the names they need.
class MagicFlow extends HomeFlow<MagicHost> {
  MagicFlow(super.home);

  /// The open person as last saved, until the scan has read the page.
  (NoteRef, String, NoteRef)? _savedPersonMemo;

  Future<String?> askText(String title, {String? initialValue}) async {
    final input = TextEditingController(text: initialValue);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: home.dialogField(
          input,
          label: title,
          autofocus: true,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, input.text),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    return value?.trim();
  }

  String _selectedText() {
    if (home.mode == 'normal') return home.richController.selectedPlainText;
    final editor = home.sourceController;
    final selection = editor.selection;
    if (!selection.isValid || selection.isCollapsed) return '';
    return editor.text.substring(selection.start, selection.end);
  }

  void applyMagic(MagicRequest request) {
    final current = currentNoteRef();
    if (current?.isProjectFile == true &&
        !magicActionAllowedInProjectFile(request.action)) {
      showSnack(context, kProjectFileLinkHint);
      return;
    }
    if (home.mode == 'normal') {
      home.richController.applyMagic(request);
      return;
    }
    final editor = home.sourceController;
    final edit = applyMagicEdit(editor.text, editor.selection, request);
    editor.value = TextEditingValue(text: edit.text, selection: edit.selection);
    home.queueAutosave();
  }

  Future<NoteRef?> chooseNote({
    String? kind,
    bool create = false,
    String? heading,
  }) async {
    final notes = (index?.notes ?? const <NoteRef>[])
        .where((note) => kind == null || note.kind == kind)
        .toList();
    final chosen = await showAppSheet<Object>(
      context,
      builder: (context) => NotePickerSheet(
        notes: notes,
        heading: heading,
        recency: _recency,
        createLabel: create ? 'Create ${kind ?? 'page'}' : null,
      ),
    );
    if (chosen is NoteRef) return chosen;
    if (chosen != NotePickerSheet.createSentinel || !context.mounted) {
      return null;
    }
    if (toldReader(context, workspace)) return null;
    final title = await askText(
      'New ${kind ?? 'page'}',
      initialValue: _selectedText(),
    );
    if (title == null || title.isEmpty || vault == null) return null;
    final result = await workspace.openOrCreatePage(
      title,
      kind: kind ?? 'note',
    );
    if (result.existed && context.mounted) {
      showSnack(
        context,
        'Using existing page ${workspace.index?.notesByPath[result.path]?.title ?? title}',
      );
    }
    unawaited(workspace.refreshIndex(always: true));
    return scanNote(result.path, await workspace.readNote(result.path));
  }

  Map<String, int> get _recency => {
    for (final (place, path) in home.recentPaths().indexed) path: place,
  };

  List<NoteRef> get _entities =>
      (index?.notes ?? const <NoteRef>[])
          .where((item) => !structuralNoteKinds.contains(item.kind))
          .toList()
        ..sort((a, b) => a.title.compareTo(b.title));

  Future<NoteRef?> chooseEntity({String? initialName}) async {
    final chosen = await showAppSheet<Object>(
      context,
      builder: (context) => NotePickerSheet(
        notes: _entities,
        recency: _recency,
        createLabel: 'New person or place',
        subtitleFor: (note) => note.kind,
      ),
    );
    if (chosen is NoteRef) return chosen;
    return chosen == NotePickerSheet.createSentinel
        ? createEntity(initialName: initialName)
        : null;
  }

  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf = const [],
  }) async {
    if (toldReader(context, workspace)) return null;
    final title = TextEditingController(text: initialName);
    final kindField = TextEditingController(text: initialKind);
    final aliases = TextEditingController();
    final fieldControllers = <String, TextEditingController>{};
    final selectedIcons = <String, String>{};
    var kindListenerAttached = false;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!kindListenerAttached) {
            kindListenerAttached = true;
            kindField.addListener(() => setDialogState(() {}));
            title.addListener(() => setDialogState(() {}));
          }
          final chosenKind = kindField.text.trim();
          final needsIcon =
              chosenKind.isNotEmpty &&
              !kindRegistry.value.containsKey(chosenKind);
          final selectedIcon =
              selectedIcons[chosenKind] ??
              kindIconPalette.entries
                  .where((entry) => entry.value == iconForKind(chosenKind))
                  .firstOrNull
                  ?.key ??
              'category';
          final fields = entityFieldsForKind(chosenKind, kindRegistry.value);
          for (final field in fields) {
            fieldControllers.putIfAbsent(field, TextEditingController.new);
          }
          return AlertDialog(
            title: const Text('New person or place'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                home.dialogField(title, label: 'Name', autofocus: true),
                const SizedBox(height: kSpace12),
                DropdownMenu<String>(
                  key: const ValueKey('entity-kind'),
                  expandedInsets: EdgeInsets.zero,
                  controller: kindField,
                  label: const Text('Kind'),
                  trailingIcon: const Icon(
                    Icons.arrow_drop_down,
                    semanticLabel: 'Show kinds',
                  ),
                  selectedTrailingIcon: const Icon(
                    Icons.arrow_drop_up,
                    semanticLabel: 'Hide kinds',
                  ),
                  requestFocusOnTap: true,
                  enableFilter: true,
                  dropdownMenuEntries:
                      entityKindChoices([
                            ...kindRegistry.value.keys,
                            ...?index?.notes.map((n) => n.kind),
                          ])
                          .map(
                            (value) =>
                                DropdownMenuEntry(value: value, label: value),
                          )
                          .toList(),
                ),
                const SizedBox(height: kSpace12),
                if (needsIcon) ...[
                  const Text('Kind icon'),
                  KindIconPicker(
                    selected: selectedIcon,
                    onSelected: (icon) =>
                        setDialogState(() => selectedIcons[chosenKind] = icon),
                  ),
                  const SizedBox(height: kSpace12),
                ],
                home.dialogField(aliases, label: 'Aliases, comma-separated'),
                const SizedBox(height: kSpace12),
                for (final field in fields)
                  KeyedSubtree(
                    key: ValueKey('entity-field-$field'),
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: field == fields.last ? 0 : kSpace12,
                      ),
                      child: home.dialogField(
                        fieldControllers[field]!,
                        label: entityFieldLabel(field),
                        keyboardType: field == 'email'
                            ? TextInputType.emailAddress
                            : field == 'link'
                            ? TextInputType.url
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: title.text.trim().isEmpty || chosenKind.isEmpty
                    ? null
                    : () => Navigator.pop(context, true),
                child: const Text('Create'),
              ),
            ],
          );
        },
      ),
    );
    final name = title.text.trim();
    final entityKind = kindField.text.trim();
    final v = vault;
    if (save != true || name.isEmpty || entityKind.isEmpty || v == null) {
      return null;
    }
    final existing = findExistingPage(index?.notes ?? const [], name);
    if (existing != null) {
      if (context.mounted) {
        showSnack(context, 'Using existing page ${existing.title}');
      }
      return existing;
    }
    if (!kindRegistry.value.containsKey(entityKind)) {
      try {
        await workspace.configureKind(
          entityKind,
          icon:
              selectedIcons[entityKind] ??
              kindIconPalette.entries
                  .where((entry) => entry.value == iconForKind(entityKind))
                  .firstOrNull
                  ?.key ??
              'category',
          label: labelForKind(entityKind) == kUnnamedKind
              ? entityKind
              : labelForKind(entityKind),
        );
      } catch (error, stack) {
        failed('save the icon', error, stack);
        return null;
      }
      if (!identical(vault, v)) return null;
    }
    return writeEntityNote(
      name,
      entityKind,
      aliases: csvValues(aliases.text),
      fields: {
        for (final field in entityFieldsForKind(entityKind, kindRegistry.value))
          if (fieldControllers[field]?.text.trim().isNotEmpty ?? false)
            field: fieldControllers[field]!.text.trim(),
      },
      partOf: partOf,
    );
  }

  Future<NoteRef?> writeEntityNote(
    String name,
    String kind, {
    List<String> aliases = const [],
    Map<String, String> fields = const {},
    List<String> partOf = const [],
  }) async {
    final file = await workspace.createPage(name, exclusive: true);
    late String updated;
    // Over the page as it is then: a sync may have written it since.
    if (!await workspace.mutateNote(file, (source) {
      final created = scanNote(file, source);
      return updated = replaceNoteHeader(
        source,
        NoteMetadataDraft(
          id: created.id,
          title: created.title,
          kind: kind,
          tags: created.tags,
          aliases: aliases,
          properties: {
            ...created.properties,
            ...fields,
            if (partOf.isNotEmpty)
              'part_of': partOfValue(
                partOf,
                partOfResolver(index?.notes ?? const []),
              ),
          },
        ),
      );
    })) {
      failed(
        'save the details of $name',
        StateError('Nothing was written'),
        StackTrace.current,
      );
      return null;
    }
    unawaited(workspace.refreshIndex(always: true));
    return scanNote(file, updated);
  }

  void updatePartOf(String parentId, {bool remove = false}) {
    final current = currentNoteRef();
    if (current == null) return;
    final source = currentSource();
    final updated = _withPartOf(current.path, source, parentId, remove: remove);
    if (remove && updated == source) {
      showSnack(context, 'The page does not name it, so nothing was removed.');
      return;
    }
    home.loadSource(updated);
    home.queueAutosave();
    rebuild(() {});
  }

  /// [source] of the page [path] as a part of [parentId], or no longer.
  String _withPartOf(
    String path,
    String source,
    String parentId, {
    bool remove = false,
  }) {
    final fresh = scanNote(path, source);
    final resolve = partOfResolver(index?.notes ?? const []);
    String idOf(String item) {
      final target = partOfTargets(item).firstOrNull ?? item;
      return resolve(target)?.id ?? target;
    }

    final parent = idOf(parentId);

    // Existing entries keep their spelling in default mode; link mode
    // rewrites the whole list through partOfValue.
    final value = fresh.properties['part_of'];
    final parents = <String>[
      if (value is String) value,
      if (value is List) ...value.whereType<String>(),
    ];
    var updated = source;
    if (remove && fresh.project != null && idOf(fresh.project!) == parent) {
      updated = replaceNoteFields(updated, const {'project': 'none'});
    }
    if (remove) {
      parents.removeWhere((item) => idOf(item) == parent);
      updated = removeBodyPartOf(
        updated,
        (item) => idOf(item) == parent,
        path: path,
      );
    } else if (!parents.any((item) => idOf(item) == parentId)) {
      parents.add(parentId);
    }
    if (remove && parents.isEmpty) {
      updated = removeNoteProperty(updated, 'part_of');
    } else {
      updated = replaceNotePartOf(
        updated,
        NoteMetadataDraft.fromNote(fresh),
        partOfWritesLinks
            ? partOfValue(parents.expand(partOfTargets), resolve)
            : parents,
      );
    }
    return updated;
  }

  /// Puts a page, asked for, in the open one.
  Future<void> addChild() async {
    final parent = currentNoteRef();
    final opened = vault;
    if (parent == null) return;
    final child = await showAppSheet<NoteRef>(
      context,
      builder: (context) => NotePickerSheet(
        heading: 'Add a page to ${parent.title}',
        notes: [
          for (final note in index?.notes ?? const <NoteRef>[])
            if (note.id != parent.id &&
                (note.kind == 'note' ||
                    !structuralNoteKinds.contains(note.kind)) &&
                note.kind != 'chapter' &&
                !note.partOf.contains(parent.id))
              note,
        ]..sort((a, b) => a.title.compareTo(b.title)),
        recency: _recency,
        showDismissHint: false,
        subtitleFor: (note) => note.kind,
      ),
    );
    if (!context.mounted || child == null || !identical(vault, opened)) return;
    final added = await home.mutateNoteHeader(
      child,
      (source) => _withPartOf(child.path, source, parent.id),
    );
    if (!added || !context.mounted || !identical(vault, opened)) return;
    unawaited(workspace.refreshIndex(always: true));
    showSnack(context, '“${child.title}” is now in “${parent.title}”');
  }

  Future<void> addParent() async {
    if (toldReader(context, workspace)) return;
    final path = note;
    final opened = vault;
    final parent = await chooseEntity();
    if (!context.mounted ||
        parent == null ||
        note != path ||
        !identical(vault, opened)) {
      return;
    }
    updatePartOf(parent.id);
    showSnack(context, 'This page is now in “${parent.title}”');
  }

  /// Links a mother or father of [person] in the Parents field, the one the
  /// family tree reads.
  Future<void> addFamilyParent(
    NoteRef person,
    List<TableColumn> columns,
    PickRelation pick,
  ) async {
    final opened = vault;
    // The first parent may create the field in a vault without a family tree.
    final column =
        columns
            .where((column) => column.name == 'parents' && column.range != null)
            .firstOrNull ??
        const TableColumn(
          'parents',
          ColumnType.entity,
          label: 'Parents',
          multiple: true,
          range: 'person',
        );
    // Links as they are; bare names with commas between them, one link each,
    // also when they stand beside a link.
    final parts = RegExp(r'\[\[.*?\]\]|(?:(?!\[\[)[^,])+');
    String links(Object? stored) => [
      for (final item in stored is List ? stored : [?stored])
        for (final match in parts.allMatches('$item'))
          if (match[0]!.trim() case final part when part.isNotEmpty)
            part.startsWith('[[') ? part : '[[$part]]',
    ].join(', ');

    final parent = await pick(
      context,
      column,
      links(person.properties[column.name]),
      rowPath: person.path,
    );
    if (!context.mounted ||
        parent == null ||
        parent.id.isEmpty ||
        !identical(vault, opened)) {
      return;
    }
    final added = await home.mutateNoteHeader(
      person,
      (source) => applyTypedProperty(
        source,
        person.path,
        column,
        linkAdded(
          links(scanNote(person.path, source).properties[column.name]),
          column,
          parent.id,
          parent.title,
        ),
      ),
    );
    if (added && context.mounted) {
      showSnack(context, 'Added ${parent.title} as a parent');
    }
  }

  /// Asks for a draft note and inserts `#draft[...]` at the caret; adds the
  /// template's `draft` import to the file when it is missing.
  Future<void> _insertDraftNote() async {
    final project = home.projectPreview;
    final path = note;
    if (project == null || project.path != path) {
      showSnack(context, 'Draft notes work in project chapters');
      return;
    }
    final template = draftTemplate(project.files);
    if (template == null) {
      showSnack(context, 'Add #let draft(body) to the project template first');
      return;
    }
    final body = await askText('Draft note', initialValue: _selectedText());
    if (!context.mounted || note != path || body == null || body.isEmpty) {
      return;
    }
    if (!draftBodyBalanced(body)) {
      showSnack(context, 'Draft note brackets [ ] do not match');
      return;
    }
    applyMagic(MagicRequest(action: MagicAction.draft, value: body));
    final source = currentSource();
    final imported = withDraftImport(
      source,
      draftImportPath(project.rel, template),
    );
    if (imported != source) {
      home.loadSource(imported);
      home.queueAutosave();
    }
  }

  /// Edits a draft note's text in place.
  Future<void> editDraftNote(String protectedId) async {
    final source = home.richController.protectedSource(protectedId).trim();
    final body = source.substring('#draft['.length, source.length - 1);
    final edit = BlockWrite(
      context,
      workspace,
      home.richController,
      protectedId,
    );
    final updated = await askText('Draft note', initialValue: body);
    if (!context.mounted || updated == null || updated == body) return;
    if (!draftBodyBalanced(updated)) {
      showSnack(context, 'Draft note brackets [ ] do not match');
      return;
    }
    final next = updated.isEmpty ? "" : "#draft[$updated]";
    await edit.block(source, next, updated);
  }

  Future<void> runMagic(MagicAction action) async {
    final current = currentNoteRef();
    if (current?.isProjectFile == true &&
        !magicActionAllowedInProjectFile(action)) {
      showSnack(context, kProjectFileLinkHint);
      return;
    }
    switch (action) {
      case MagicAction.draft:
        await _insertDraftNote();
        return;
      case MagicAction.bold:
      case MagicAction.italic:
      case MagicAction.heading:
      case MagicAction.list:
      case MagicAction.strike:
      case MagicAction.underline:
      case MagicAction.mono:
        applyMagic(MagicRequest(action: action));
        return;
      case MagicAction.highlight:
        // The four highlight colours used to be reachable only by long-
        // pressing the toolbar button, which tooltips advertise but Android
        // has no way to discover. Surface them explicitly here instead.
        final chosen = await showAppSheet<String>(
          context,
          builder: (context) => AppSheet(
            title: 'Highlight',
            children: [
              for (final (fill, label) in kHighlightChoices)
                ListTile(
                  leading: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: highlightSwatchColor(fill),
                      borderRadius: BorderRadius.circular(kRadiusSmall),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  title: Text(label),
                  onTap: () => Navigator.pop(context, fill),
                ),
            ],
          ),
        );
        if (!context.mounted) return;
        if (chosen == null) return;
        applyMagic(MagicRequest(action: MagicAction.highlight, value: chosen));
        return;
      case MagicAction.equation:
        final selected = _selectedText();
        final value = selected.isEmpty ? await askText('Equation') : selected;
        if (value == null || value.isEmpty) return;
        applyMagic(MagicRequest(action: action, value: value));
        return;
      case MagicAction.table:
        if (home.mode == 'normal' &&
            home.richController.selectedPlainLines != null) {
          final lines = home.richController.selectedPlainLines!;
          final table = await showToTableSheet(context, lines);
          if (table != null) {
            home.richController.convertSelectionToTable(source: table);
          }
          return;
        }
        final size = await _askTableSize();
        if (size == null) return;
        final tableName = size.$3;
        if (tableName != null) {
          await _insertDataTable(tableName, size.$2);
          return;
        }
        applyMagic(
          MagicRequest(
            action: MagicAction.table,
            rows: size.$1,
            columns: size.$2,
          ),
        );
        return;
      case MagicAction.noteLink:
        final target = await chooseNote(create: true);
        if (target == null) return;
        var text = '';
        try {
          text = await vault?.storage.readText(target.path) ?? '';
        } catch (error, stack) {
          unawaited(AppLog.instance?.record('read page parts', error, stack));
          if (!context.mounted) return;
          showSnack(
            context,
            'The headings of ${target.title} could not be read. '
            'The link goes to the whole page.',
          );
        }
        final parts = pageParts(text);
        final choice = parts.isEmpty || !context.mounted
            ? (null,)
            : await showAppSheet<(PagePart?,)>(
                context,
                isScrollControlled: true,
                builder: (_) =>
                    LinkPartSheet(title: target.title, parts: parts),
              );
        if (choice == null) return;
        final part = choice.$1;
        final passage = part?.passage;
        applyMagic(
          MagicRequest(
            action: action,
            id: target.id,
            value: part == null
                ? target.title
                : passage == null
                ? '${target.title} › ${part.heading}'
                : '${target.title}, p. ${passage.page}',
            heading: part?.heading,
            label: passage?.id,
          ),
        );
        return;
      case MagicAction.mention:
        final target = await chooseEntity();
        if (target != null) {
          applyMagic(
            MagicRequest(action: action, id: target.id, value: target.title),
          );
        }
        return;
      case MagicAction.project:
        await addParent();
        return;
      case MagicAction.tag:
        final value = await askText('Tag', initialValue: _selectedText());
        if (value != null && value.isNotEmpty) {
          applyMagic(MagicRequest(action: action, value: value));
        }
        return;
      case MagicAction.task:
        final selected = _selectedText();
        if (selected.contains('\n')) {
          final lines = selected
              .split('\n')
              .map(
                (l) => l
                    .replaceFirst(RegExp(r'^(?:[•☐☑] |\d+\. |[-+] )'), '')
                    .trim(),
              )
              .where((l) => l.isNotEmpty)
              .toList();
          if (lines.length >= 2) {
            final reserved = <String>{};
            final tasks = <({String id, String text})>[];
            final normal = home.mode == 'normal';
            final field = normal ? home.richController : home.sourceController;
            final before = field.value;
            for (final line in lines) {
              final id = await vault!.nextTaskId(line, reserved: reserved);
              reserved.add(id);
              tasks.add((id: id, text: line));
            }
            // The ids can wait for the index: what is selected now may be other
            // text, which the tasks would replace.
            final now = field.value;
            if ((home.mode == 'normal') != normal ||
                now.text != before.text ||
                now.selection != before.selection) {
              magicFeedback('The selection has changed. Try again.');
              return;
            }
            if (normal) {
              home.richController.insertTasks(tasks);
            } else {
              final snippets = tasks
                  .map((t) => taskSnippet(id: t.id, text: t.text))
                  .join('\n\n');
              final editor = home.sourceController;
              final selection = editor.selection;
              final start = selection.isValid
                  ? selection.start
                  : editor.text.length;
              final end = selection.isValid
                  ? selection.end
                  : editor.text.length;
              final before = editor.text.substring(0, start);
              final after = editor.text
                  .substring(end)
                  .replaceFirst(RegExp(r'^\n+'), '');
              final prefix = before.isEmpty
                  ? ''
                  : before.endsWith('\n\n')
                  ? ''
                  : before.endsWith('\n')
                  ? '\n'
                  : '\n\n';
              final inserted = '$prefix$snippets\n\n';
              editor.value = TextEditingValue(
                text: '$before$inserted$after',
                selection: TextSelection.collapsed(
                  offset: start + inserted.length,
                ),
              );
              home.queueAutosave();
            }
            return;
          }
        }
        if (home.mode == 'normal') {
          final made = await home.richController.createTaskLine();
          if (context.mounted) {
            showSnack(
              context,
              made
                  ? 'Task added. Find it in Library, Tasks.'
                  : home.richController.onTaskLine
                  ? 'This line is a task already.'
                  : 'Put the cursor on a line of text or a list to make a task.',
            );
          }
        } else {
          final editor = home.sourceController;
          final caret = editor.selection.isValid
              ? editor.selection.extentOffset
              : editor.text.length;
          final start = caret == 0
              ? 0
              : editor.text.lastIndexOf('\n', caret - 1) + 1;
          final lineEnd = editor.text.indexOf('\n', caret);
          final end = lineEnd < 0 ? editor.text.length : lineEnd;
          final original = editor.text;
          final opened = vault!;
          final text = original.substring(start, end);
          final taskId = await vault!.nextTaskId(text);
          if (!context.mounted ||
              !identical(vault, opened) ||
              editor.text != original) {
            return;
          }
          final snippet = taskSnippet(id: taskId, text: text);
          editor.value = TextEditingValue(
            text: editor.text.replaceRange(start, end, snippet),
            selection: TextSelection.collapsed(offset: start + snippet.length),
          );
          home.queueAutosave();
        }
        return;
      case MagicAction.time:
        applyMagic(
          MagicRequest(action: action, value: localTime(DateTime.now())),
        );
        return;
      case MagicAction.date:
        final selected = _selectedText().replaceAll(RegExp(r'[^0-9-]'), '');
        final parsed = _parseMagicDate(selected);
        final date =
            parsed ??
            await pickDay(
              context,
              firstDate: DateTime(1900),
              lastDate: DateTime(2200),
              initialDate: DateTime.now(),
            );
        if (date != null) {
          applyMagic(MagicRequest(action: action, value: isoDay(date)));
        }
        return;
      case MagicAction.citation:
        final key = await home.chooseCitation();
        if (key != null) {
          applyMagic(MagicRequest(action: action, value: key));
        }
        return;
      case MagicAction.attachment:
        await home.insertAttachment();
        return;
      case MagicAction.photo:
        await home.insertAttachment(photo: true);
        return;
      case MagicAction.audio:
        await home.insertAudio();
        return;
      case MagicAction.report:
        await home.createReport();
        return;
      case MagicAction.articles:
        await home.saveLinksAsArticles();
        return;
      case MagicAction.block:
        final id = await showAppSheet<String>(
          context,
          isScrollControlled: true,
          builder: (_) => const BlockPaletteSheet(),
        );
        if (!context.mounted || id == null) return;
        final tile = kBlockTiles.firstWhere((t) => t.id == id);
        if (tile.action != null) {
          await runMagic(tile.action!);
          return;
        }
        applyMagic(
          MagicRequest(
            action: MagicAction.block,
            value: kBlockSnippets[id],
            kind: tile.inline ? 'inline' : null,
          ),
        );
        return;
    }
  }

  NoteRef? currentNoteRef() {
    final v = vault;
    final file = note;
    if (v == null || file == null) return null;
    final indexed = index?.notesByPath[file];
    // Details can rebuild before the scan catches up with a saved parent.
    if (indexed != null && indexed.kind == 'person') {
      final saved = workspace.recentWrites.sourceFor(file);
      if (saved != null) {
        if (_savedPersonMemo case (
          final from,
          final source,
          final person,
        ) when identical(from, indexed) && identical(source, saved)) {
          return person;
        }
        final person = indexed.copyWith(
          properties: scanNote(file, saved).properties,
        );
        _savedPersonMemo = (indexed, saved, person);
        return person;
      }
    }
    return indexed;
  }

  DateTime? _parseMagicDate(String value) {
    if (RegExp(r'^\d{8}$').hasMatch(value)) {
      return DateTime(
        int.parse(value.substring(0, 4)),
        int.parse(value.substring(4, 6)),
        int.parse(value.substring(6, 8)),
      );
    }
    return DateTime.tryParse(value);
  }

  Future<void> _insertDataTable(String name, int columns) async {
    final storage = vault?.storage;
    if (storage == null) return;
    final String path;
    try {
      path = await createDataTable(storage, name, columns);
    } catch (error, stack) {
      failed('make the table', error, stack);
      return;
    }
    applyMagic(
      MagicRequest(
        action: MagicAction.attachment,
        value: '/$path',
        kind: 'file',
      ),
    );
    if (!context.mounted) return;
    final closed = Completer<void>();
    await openTableForAttachment(
      context,
      storage,
      path,
      onClosed: closed.complete,
    );
    await closed.future;
    home.csvRowCounts.refresh(path);
  }

  /// (rows, columns, name): a non-null name means a data table in assets/.
  Future<(int, int, String?)?> _askTableSize() async {
    final rows = TextEditingController(text: '2');
    final columns = TextEditingController(text: '2');
    final name = TextEditingController();
    var dataTable = false;
    String? error;
    final result = await showDialog<(int, int, String?)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Table size'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('In this page')),
                  ButtonSegment(value: true, label: Text('Data table')),
                ],
                selected: {dataTable},
                onSelectionChanged: (v) =>
                    setDialogState(() => dataTable = v.single),
              ),
              const SizedBox(height: kSpace12),
              if (dataTable) ...[
                home.dialogField(name, label: 'Name', autofocus: true),
                const SizedBox(height: kSpace12),
              ],
              Row(
                children: [
                  if (!dataTable) ...[
                    Expanded(
                      child: home.dialogField(
                        rows,
                        label: 'Rows',
                        autofocus: true,
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: kSpace12),
                  ],
                  Expanded(
                    child: home.dialogField(
                      columns,
                      label: 'Columns',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: kSpace8),
                  child: Text(error!),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final rowCount = int.tryParse(rows.text);
                final columnCount = int.tryParse(columns.text);
                if (dataTable && name.text.trim().isEmpty) {
                  setDialogState(() => error = 'Enter a name');
                  return;
                }
                if (rowCount == null ||
                    columnCount == null ||
                    rowCount < 1 ||
                    rowCount > 10 ||
                    columnCount < 1 ||
                    columnCount > 10) {
                  setDialogState(() => error = 'Use 1–10');
                  return;
                }
                Navigator.pop(context, (
                  rowCount,
                  columnCount,
                  dataTable ? name.text.trim() : null,
                ));
              },
              child: const Text('Insert'),
            ),
          ],
        ),
      ),
    );
    return result;
  }

  void magicFeedback(String message) {
    if (!mounted) return;
    showSnack(context, message);
  }
}
