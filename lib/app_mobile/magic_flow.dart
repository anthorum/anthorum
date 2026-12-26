import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show partOfTargets, partOfValue, partOfWritesLinks;
import 'package:anthorum_core/table.dart'
    show ColumnType, TableColumn, linkAdded;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart';
import '../database/anthorum_database.dart';
import '../database/paged_notes.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/note_picker_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../entity_kinds.dart';
import '../metadata_lines.dart';
import '../models.dart';
import '../project_file_guard.dart';
import '../rich_editor.dart';
import '../rich_editor/block_palette.dart';
import '../rich_editor/block_write.dart';
import '../scanner.dart';
import '../table/create_table.dart';
import '../table/csv_row_counts.dart';
import 'package:anthorum_ui/table/record_peek.dart' show PickRelation;
import '../table/table_entry.dart';
import '../table/to_table_sheet.dart';
import '../table/typed_property.dart';
import '../thesis/draft_notes.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../widgets/kind_icon_picker.dart';
import '../widgets/link_part_sheet.dart';
import '../widgets/vaults_sheet.dart';
import 'home_flow.dart';
import 'note_text.dart';

/// What [MagicFlow] needs from the home screen besides [HomeHost].
abstract interface class MagicHost implements HomeHost {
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

  Future<void> insertAttachment();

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
    // The index list opens the sheet at once; the paged database read, which
    // can take seconds on a large vault, replaces it when done (AU.5).
    final notes = (index?.notes ?? const <NoteRef>[])
        .where((note) => kind == null || note.kind == kind)
        .toList();
    final chosen = await showAppSheet<Object>(
      context,
      builder: (context) => NotePickerSheet(
        notes: notes,
        pendingNotes: pagedPickerNotes(kind: kind),
        heading: heading,
        createLabel: create ? 'Create ${kind ?? 'page'}' : null,
      ),
    );
    if (chosen is NoteRef) return chosen;
    if (chosen != NotePickerSheet.createSentinel) return null;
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
        pendingNotes: pagedPickerNotes().then(
          (paged) => paged == null
              ? null
              : [
                  ...paged.where(
                    (item) => !structuralNoteKinds.contains(item.kind),
                  ),
                ],
        ),
        createLabel: 'New person or place',
        subtitleFor: (note) => note.kind,
      ),
    );
    if (chosen is NoteRef) return chosen;
    return chosen == NotePickerSheet.createSentinel
        ? createEntity(initialName: initialName)
        : null;
  }

  /// The move-to-app-storage backup, or null once the user deleted it (the
  /// sync screen kept showing a folder that no longer existed).
  Future<String?> existingBackup(String? location) async {
    if (location == null) return null;
    try {
      final exists = location.startsWith('content://')
          ? (await AndroidTreeVaultStorage(
              uri: location,
              name: '',
            ).list()).isNotEmpty
          : await Directory(location).exists();
      return exists ? friendlyVaultPath(location) : null;
    } catch (_) {
      return null;
    }
  }

  /// Reads picker candidates in bounded pages when the SQLite projection is
  /// complete. An incomplete projection falls back to the live index so a
  /// background scan never makes a picker appear empty.
  Future<List<NoteRef>?> pagedPickerNotes({String? kind}) async {
    final activeEntry = workspace.entry;
    if (activeEntry == null) return null;
    try {
      final db = await home.databaseForVault(activeEntry);
      if (db == null || !await db.nodeProjectionComplete()) return null;
      final notes = <String, NoteRef>{};
      // Sync deletes files without touching their rows (W45.21), so a row
      // counts only while the index still has its file. A changed header id
      // leaves the old row on the same path: one row per path, the index's id
      // first. A row with local revisions is never re-projected, so its title
      // and kind come from the index (W50.14); filter by kind after that.
      final live = workspace.index?.notesByPath;
      String? cursor;
      do {
        final page = await db.pageNodeSummaries(afterId: cursor);
        for (final summary in page.nodes) {
          addLivePagedNote(notes, summary, live);
        }
        cursor = page.nextCursor;
      } while (cursor != null);
      addIndexOnlyNotes(notes, live);
      return [
        for (final note in notes.values)
          if (kind == null || note.kind == kind) note,
      ];
    } catch (_) {
      return null;
    }
  }

  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf = const [],
  }) async {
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
                onPressed: () => Navigator.pop(context, true),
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
    final source = await workspace.readNote(file);
    final created = scanNote(file, source);
    final updated = replaceNoteHeader(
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
    if (!await workspace.mutateNote(file, (_) => updated)) {
      return null;
    }
    unawaited(workspace.refreshIndex(always: true));
    return scanNote(file, updated);
  }

  void updatePartOf(String parentId, {bool remove = false}) {
    final current = currentNoteRef();
    if (current == null) return;
    final source = currentSource();
    final fresh = scanNote(current.path, source);
    final resolve = partOfResolver(index?.notes ?? const []);
    String idOf(String item) {
      final target = partOfTargets(item).firstOrNull ?? item;
      return resolve(target)?.id ?? target;
    }

    // Existing entries keep their spelling in default mode; link mode
    // rewrites the whole list through partOfValue.
    final value = fresh.properties['part_of'];
    final parents = <String>[
      if (value is String) value,
      if (value is List) ...value.whereType<String>(),
    ];
    var updated = source;
    if (remove && fresh.project == parentId) {
      updated = replaceNoteFields(updated, const {'project': 'none'});
    }
    if (remove) {
      parents.removeWhere((item) => idOf(item) == parentId);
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
    home.loadSource(updated);
    home.queueAutosave();
    rebuild(() {});
  }

  Future<void> addParent() async {
    final path = note;
    final opened = vault;
    final parent = await chooseEntity();
    if (!mounted ||
        parent == null ||
        note != path ||
        !identical(vault, opened)) {
      return;
    }
    updatePartOf(parent.id);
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
        final parts = pageParts(
          await vault?.storage.readText(target.path).catchError((_) => '') ??
              '',
        );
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
            for (final line in lines) {
              final id = await vault!.nextTaskId(line, reserved: reserved);
              reserved.add(id);
              tasks.add((id: id, text: line));
            }
            if (home.mode == 'normal') {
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
          if (!await home.richController.createTaskLine() && context.mounted) {
            showSnack(
              context,
              home.richController.onTaskLine
                  ? 'This line is a task already.'
                  : 'Put the cursor on a line of text or a list to make a task.',
            );
          }
        } else {
          final editor = home.sourceController;
          final caret = editor.selection.isValid
              ? editor.selection.extentOffset
              : editor.text.length;
          final start =
              editor.text.lastIndexOf(
                '\n',
                (caret - 1).clamp(0, editor.text.length),
              ) +
              1;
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
            await showDatePicker(
              context: context,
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
