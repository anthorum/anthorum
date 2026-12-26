/// Reading and changing one task call in Typst source.
library;

import 'package:anthorum_core/scanner.dart';

import 'package:anthorum_core/models.dart';

TaskRef taskFromSource(String source, {String notePath = ''}) {
  final id = taskField(source, 'id')!;
  return TaskRef(
    id: id,
    notePath: notePath,
    text: taskField(source, 'text')!,
    status: taskField(source, 'status') ?? 'todo',
    priority: taskField(source, 'priority') ?? 'normal',
    due: taskField(source, 'due'),
    scheduled: taskField(source, 'scheduled'),
    recurrence: taskField(source, 'recurrence'),
    clocked: taskClocked(source, id),
    properties: taskProperties(source),
  );
}

/// Sets only [field]; every other task field keeps its bytes.
String setOneTaskField(String source, String id, String field, String value) =>
    switch (field) {
      'priority' => setTaskFields(source, id, priority: value),
      'due' => setTaskFields(source, id, due: value == 'none' ? null : value),
      'scheduled' => setTaskFields(
        source,
        id,
        scheduled: value == 'none' ? null : value,
      ),
      'repeat' => setTaskFields(
        source,
        id,
        recurrence: value == 'none' ? null : value,
      ),
      _ => throw ArgumentError.value(field, 'field'),
    };
