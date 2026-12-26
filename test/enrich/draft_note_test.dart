import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/thesis/draft_notes.dart';

import '../fixtures/typst_project.dart';

void main() {
  test('Draft note inserts #draft[...] with the body as written', () {
    final edit = applyMagicEdit(
      'see ',
      const TextSelection.collapsed(offset: 4),
      const MagicRequest(action: MagicAction.draft, value: 'check *this*'),
    );
    expect(edit.text, 'see #draft[check *this*]');
  });

  test('a body with unbalanced brackets is refused', () {
    expect(draftBodyBalanced('ask [Hitch] about it'), isTrue);
    expect(draftBodyBalanced('a ] b'), isFalse);
    expect(draftBodyBalanced('a [ b'), isFalse);
  });

  test('the template that defines draft is found among project files', () {
    final files = {
      for (final e in typstProjectFixture.entries)
        e.key: Uint8List.fromList(utf8.encode(e.value)),
    };
    expect(draftTemplate(files), 'template.typ');
    expect(draftTemplate({'main.typ': Uint8List(0)}), isNull);
  });

  test('a chapter gets the draft import once, after its imports', () {
    expect(
      draftImportPath('chapters/02-method.typ', 'template.typ'),
      '../template.typ',
    );
    expect(draftImportPath('notes.typ', 'lib/t.typ'), 'lib/t.typ');
    const line = '#import "../template.typ": draft';
    expect(
      withDraftImport('= Method\n', '../template.typ'),
      '$line\n\n= Method\n',
    );
    expect(
      withDraftImport('#import "x.typ": y\n\n= M\n', '../template.typ'),
      '#import "x.typ": y\n$line\n\n= M\n',
    );
    const imported = '#import "../template.typ": draft\n\n= Intro\n';
    expect(withDraftImport(imported, '../template.typ'), imported);
  });
}
