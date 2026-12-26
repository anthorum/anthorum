import 'dart:async';
import 'package:anthorum_core/anthorum_core.dart';

class SourceInspector implements TypstInspector {
  int calls = 0;

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    calls++;
    final note = scanNote(input.path, input.source);
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': note.id,
          'title': note.title,
          'kind': note.kind,
          'tags': note.tags,
          'aliases': note.aliases,
          'properties': note.properties,
        },
      ),
      for (final target in note.outgoingLinks)
        TypstMetadataRecord(
          label: '<tylog-link>',
          value: {'schema': 1, 'entity': 'link', 'target': target},
        ),
    ];
  }
}

class FailingInspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) =>
      throw StateError('fixture does not compile');
}
