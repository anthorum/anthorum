@Tags(['audit'])
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

/// Editing+parsing systemic audit harness (synthetic edits are a required regression gate).
/// Run: `flutter test test/editor/roundtrip_audit_test.dart --tags audit -r expanded`.

String _esc(String s) => s.replaceAll('\n', '↵');

String _firstDiff(String a, String b) {
  final n = a.length < b.length ? a.length : b.length;
  var i = 0;
  while (i < n && a[i] == b[i]) {
    i++;
  }
  return 'len ${a.length}->${b.length} @$i: '
      'exp="${_esc(a.substring((i - 8).clamp(0, i), (i + 8).clamp(0, a.length)))}" '
      'got="${_esc(b.substring((i - 8).clamp(0, i), (i + 8).clamp(0, b.length)))}"';
}

/// Block start offsets in visibleText, mirroring AnthorumDocument._ranges
/// (blocks spaced by exactly two newlines).
List<({int start, int end, AnthorumBlockStyle style})> _ranges(AnthorumDocument d) {
  final out = <({int start, int end, AnthorumBlockStyle style})>[];
  var cursor = 0;
  for (final b in d.blocks) {
    final end = cursor + b.visibleText.length;
    out.add((start: cursor, end: end, style: b.style));
    // Mirrors AnthorumDocument.gapAfter: consecutive semantic blocks (a run of
    // tasks, say) are one newline apart, not two.
    final separator = b.separator;
    cursor =
        end +
        (separator.isEmpty
            ? 2
            : RegExp(r'\n[ \t]*\n').hasMatch(separator)
            ? 2
            : 1);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final synthetic = <String, String>{
    'para-before-block(+72)': '- a\n- b\n\ntqwe\n\nDo we?\n\\- x',
    'para-after-list(+74)': '- list 01\n- list 02\n\nt\n\n',
    'trailing-blank': 'hello\n\n',
    'double-blanks': 'a\n\n\n\nb',
    'leading-dash-para': r'\- not a list',
    'raw-dash-list': '- one\n- two\n\nafter',
    'numbered-list': '+ one\n+ two',
    'adjacent-lists': '- a\n\n- b',
    'heading-then-para': '= Title\n\nbody',
    'task-then-para': '#tylog.task(id: "t1", text: "Ship it")\n\nbody',
    'nested-list': '- a\n  - b\n    + c\n  1. d',
    'list-item-tasks':
        '- #tylog.task(id: "t1", text: "Buy milk", status: "done")\n'
        '  - #tylog.task(id: "t2", text: "Sub", status: "done")\n\nafter',
    'equation-then-para':
        r'$x^2$'
        '\n\nbody',
    'inline-mix': '#strong[b] #emph[i] #strike[s]\n\nplain',
    'para-para': 'alpha\n\nbeta',
    'three-paras': 'one\n\ntwo\n\nthree',
  };

  final identityFail = <String>[]; // Invariant 1
  // Invariant 2: revert -> bucket by "op @ boundary : prevStyle>curStyle"
  final editByPattern = <String, int>{};
  final editExample = <String, String>{};
  var editTried = 0;
  var editRevert = 0;

  void checkIdentity(String label, String source) {
    try {
      final d = AnthorumDocument.parse(source);
      final round = AnthorumDocument.parse(
        d.toSource(validate: false),
      ).visibleText;
      if (round != d.visibleText) {
        identityFail.add('$label :: ${_firstDiff(d.visibleText, round)}');
      }
    } catch (e) {
      identityFail.add('$label :: THREW $e');
    }
  }

  // Realistic user ops, per block: Enter at block END, Backspace at block
  // START, type-x at block END, type-x at block START-of-text.
  void checkEdits(String label, String source) {
    final errors = <Object>[];
    AnthorumEditingController make() => AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    final probe = make();
    final ranges = _ranges(probe.document);
    final len = probe.text.length;
    probe.dispose();

    void run(String op, int at, String label2) {
      if (at < 0 || at > len) return;
      editTried++;
      errors.clear();
      final c = make();
      try {
        final t = c.text;
        c.selection = TextSelection.collapsed(offset: at);
        switch (op) {
          case 'enter':
            c.value = TextEditingValue(
              text: t.replaceRange(at, at, '\n'),
              selection: TextSelection.collapsed(offset: at + 1),
            );
          case 'backspace':
            if (at == 0) return;
            c.value = TextEditingValue(
              text: t.replaceRange(at - 1, at, ''),
              selection: TextSelection.collapsed(offset: at - 1),
            );
          case 'type':
            c.value = TextEditingValue(
              text: t.replaceRange(at, at, 'x'),
              selection: TextSelection.collapsed(offset: at + 1),
            );
        }
        if (errors.isNotEmpty) {
          editRevert++;
          // Is the edit adjacent to a protected node (￼ = U+FFFC)?
          final adj =
              (at > 0 && t[at - 1] == '￼') || (at < t.length && t[at] == '￼');
          final err = '${errors.first}'.contains('protected')
              ? 'crossed-protected'
              : 'validate-fail';
          final bucket =
              '${op.padRight(9)} | '
              '${adj ? 'PROTECTED-adjacent' : 'plain-boundary  '} | $err';
          editByPattern.update(bucket, (v) => v + 1, ifAbsent: () => 1);
          editExample.putIfAbsent(bucket, () {
            final lo = (at - 20).clamp(0, t.length);
            return '$label2  ctx="${_esc(t.substring(lo, (at + 8).clamp(0, t.length)))}"';
          });
        }
      } catch (error) {
        errors.add(error);
        editRevert++;
      } finally {
        c.dispose();
      }
    }

    for (var i = 0; i < ranges.length; i++) {
      final r = ranges[i];
      final prev = i > 0 ? ranges[i - 1].style.name : '∅';
      final cur = r.style.name;
      // Enter at end of this block (before the next block boundary).
      run(
        'enter',
        r.end,
        'enter @block-end : $cur>${i + 1 < ranges.length ? ranges[i + 1].style.name : '∅'}',
      );
      // Backspace at the start of this block (deletes the separator above).
      if (i > 0) {
        run('backspace', r.start, 'backspace @block-start : $prev>$cur');
      }
      // Type at end / start of this block.
      run('type', r.end, 'type @block-end : $cur');
      run('type', r.start, 'type @block-start : $cur');
    }
  }

  // checkIdentity only ever calls toSource on a *clean* document, so it never
  // reaches the serializer. This is the one probe that does — and it is the
  // regression that was silently rewriting `  - b` to `- - b` on every save.
  test('a nested list keeps its indentation and marker kinds', () {
    final document = AnthorumDocument.parse('- a\n  - b\n    + c\n  1. d');
    // Indentation survives, and an ordered marker stays ordered instead of
    // being flattened to a bullet by the block's first-line style.
    expect(document.visibleText, '• a\n  • b\n    1. c\n  2. d');
    final at = document.visibleText.indexOf('a');
    document.replace(at, at + 1, 'A');
    expect(document.toSource(), '- A\n  - b\n    + c\n  + d');
  });

  // A Logseq block is often several lines long; the importer emits them as one
  // marker line followed by bare continuation lines. Those must not sprout
  // bullets they never had — 6152 such lines across 457 imported notes.
  test('a continuation line is not turned into a list item', () {
    final document = AnthorumDocument.parse(
      '- item one\ncontinued here\n- item two',
    );
    expect(document.visibleText, '• item one\ncontinued here\n• item two');
    final at = document.visibleText.indexOf('one');
    document.replace(at, at + 3, 'ONE');
    expect(document.toSource(), '- item ONE\ncontinued here\n- item two');
  });

  // The trailing empty bullet every Logseq page carries. It rendered as a
  // bullet followed by a literal hyphen, in 996 of the imported files.
  test('a marker with no content renders as an empty item, not a hyphen', () {
    // `-` on its own is a marker with nothing after it. It used to fall out of
    // the marker group (which required a trailing space) and render as the
    // literal text "-" behind a bullet: "• -".
    expect(AnthorumDocument.parse('- a\n-').visibleText, '• a\n• ');
  });

  test('AUDIT: serialize/parse identity + edit safety', () {
    synthetic.forEach((label, src) {
      checkIdentity('syn:$label', src);
      checkEdits('syn:$label', src);
    });

    expect(identityFail, isEmpty, reason: 'synthetic serialize/parse identity');
    expect(editTried, 108, reason: 'all synthetic boundary edits must run');
    expect(editRevert, 0, reason: 'synthetic boundary edits must succeed');

    // Real-vault sweep is opt-in (slow + machine-specific): run with
    // `AUDIT_VAULT=1 flutter test test/editor/roundtrip_audit_test.dart --tags audit`.
    final vault = Platform.environment['AUDIT_VAULT'] == '1'
        ? Directory('${Platform.environment['HOME']}/Nextcloud/TyLogVault')
        : null;
    var vaultFiles = 0;
    var editSample = 0;
    if (vault != null && vault.existsSync()) {
      final files =
          vault
              .listSync(recursive: true)
              .whereType<File>()
              .where(
                (f) => f.path.endsWith('.typ') && !f.path.contains('/_system/'),
              )
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      for (final f in files) {
        final src = f.readAsStringSync();
        final id = f.path.replaceAll('${vault.path}/', '');
        checkIdentity('vault:$id', src);
        vaultFiles++;
        if (vaultFiles % 25 == 0) {
          checkEdits('vault:$id', src);
          editSample++;
        }
      }
    }

    final patterns = editByPattern.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // ignore: avoid_print
    print('\n================ AUDIT REPORT ================');
    // ignore: avoid_print
    print('vault notes: $vaultFiles (identity) / $editSample (edit-driven)');
    // ignore: avoid_print
    print(
      'INVARIANT 1 serialize/parse identity failures: ${identityFail.length}',
    );
    for (final f in identityFail.take(15)) {
      // ignore: avoid_print
      print('   ! $f');
    }
    // ignore: avoid_print
    print(
      '\nINVARIANT 2 edit-safety: $editRevert reverts / $editTried edits '
      '(${(100 * editRevert / editTried).toStringAsFixed(1)}%) across '
      '${patterns.length} distinct patterns:',
    );
    for (final e in patterns) {
      // ignore: avoid_print
      print('   [${e.value.toString().padLeft(4)}]  ${e.key}');
      // ignore: avoid_print
      print('          e.g. "${editExample[e.key]}"');
    }
    // ignore: avoid_print
    print('============== END AUDIT REPORT ==============\n');

    // Regression gate: after the Option-1 accept-and-resync fix the
    // boundary-edit revert rate must stay near zero. Armed by default on the
    // synthetic corpus (#46); a real-vault run (AUDIT_VAULT) asserts only with
    // AUDIT_ASSERT=1. Identity must always be perfect.
    expect(identityFail, isEmpty, reason: 'serialize/parse must be identity');
    if (Platform.environment['AUDIT_ASSERT'] == '1' ||
        Platform.environment['AUDIT_VAULT'] != '1') {
      final rate = editTried == 0 ? 0.0 : editRevert / editTried;
      expect(
        rate,
        lessThan(0.01),
        reason:
            'boundary-edit revert rate regressed to '
            '${(100 * rate).toStringAsFixed(1)}%',
      );
    }
  });
}
