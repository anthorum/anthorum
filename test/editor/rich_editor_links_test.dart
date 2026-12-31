import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/mention_text.dart';
import 'package:anthorum/rich_editor/email_address.dart';
import '../support/read_link.dart';

void main() {
  test('slash-only long URL has a host label', () {
    expect(shortenUrlLabel('https://example.org/${'/' * 50}'), 'example.org');
  });
  test('email percent sign is encoded in mailto', () {
    expect(
      mailtoLinkSource('a%2Bb@example.org'),
      contains('mailto:a%252Bb@example.org'),
    );
  });
  test('custom Typst after the standard import still shows a chip', () {
    const source =
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#let custom = 1\n\nDaily text';
    final document = AnthorumDocument.parse(source);
    expect(document.blocks.first.protectedLabel, 'Special block (code)');
    expect(document.visibleText, contains('\uFFFC'));
    expect(document.toSource(), source);
  });

  test('typing before a chip that sits right under another block opens its '
      'own paragraph (W45.34)', () {
    // `#table(` is cut out of `#block[` with a single newline above it; the
    // typed paragraph kept that newline and re-parsed into the block above,
    // so the keystroke was undone.
    final dir = Directory('.dart_tool/chip_edge_test')
      ..createSync(recursive: true);
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final enter in [false, true]) {
      final saved = <String>[];
      final errors = <Object>[];
      final controller = AnthorumEditingController(
        source: '#block[\n#set text(size: 10pt)\n#table(columns: 1, [a])\n]',
        onSourceChanged: saved.add,
        onError: errors.add,
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      final text = controller.text;
      final at = text.indexOf('\u{FFFC}', 1);
      controller.selection = TextSelection.collapsed(offset: at);
      controller.value = TextEditingValue(
        text: text.replaceRange(at, at, enter ? '\n' : 'x'),
        selection: TextSelection.collapsed(offset: at + 1),
      );
      expect(errors, isEmpty, reason: 'enter=$enter');
      expect(
        saved.last,
        contains(enter ? '10pt)\n\n\n\n#table' : '10pt)\n\nx\n\n#table'),
        reason: 'enter=$enter',
      );
      final file = File('${dir.path}/out$enter.typ')
        ..writeAsStringSync(saved.last);
      final result = Process.runSync('typst', [
        'compile',
        file.path,
        '${file.path}.pdf',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }
  });

  test('a bare email parses as a mailto link atom and round-trips', () {
    final document = AnthorumDocument.parse('Email: ana.lopes@example.org now');
    final atoms = document.blocks
        .expand((block) => block.parts)
        .where((part) => part.isAtom)
        .toList();
    expect(atoms.length, 1);
    expect(
      atoms.single.source,
      '#link("mailto:ana.lopes@example.org")[ana.lopes\\@example.org]',
    );
    expect(atoms.single.label, 'ana.lopes@example.org');
    // Untouched, the bare source is preserved verbatim (no bulk rewrite)...
    expect(document.toSource(), 'Email: ana.lopes@example.org now');
    expect(
      AnthorumDocument.parse(document.toSource()).visibleText,
      document.visibleText,
    );
  });

  test('editing an email note migrates the bare address to #link on save', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'Reach me: a@b.com',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    // Append a character to the paragraph so the block becomes dirty.
    controller.value = TextEditingValue(
      text: '${controller.text}!',
      selection: TextSelection.collapsed(offset: controller.text.length + 1),
    );
    expect(saved.last, contains('#link("mailto:a@b.com")[a\\@b.com]'));
  });

  test(
    'a full stop or colon after @key is text; a figure shows its caption',
    () {
      final labels = [
        for (final source in [
          'as in @fisher1936.',
          'from Shannon @shannon1948:',
          '#figure(box(f.at("petal length")), caption: [Petals, in cm])',
          '#figure(box(f.at("petal length")))',
        ])
          AnthorumDocument.parse(source).blocks
              .expand((block) => block.parts)
              .where((part) => part.isAtom)
              .single
              .label,
      ];
      expect(labels, [
        'fisher1936',
        'shannon1948',
        'Figure: Petals, in cm',
        'Figure',
      ]);
    },
  );

  test('a citation @key stays a citation; an email @domain does not', () {
    final document = AnthorumDocument.parse(
      'write user@host.com see @knuth1984',
    );
    final sources = document.blocks
        .expand((block) => block.parts)
        .where((part) => part.isAtom)
        .map((part) => part.source)
        .toList();
    expect(sources, [
      '#link("mailto:user@host.com")[user\\@host.com]',
      '@knuth1984',
    ]);
  });

  test('typing an email then space converts it to a mailto link chip', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'Contact ',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 8);
    for (final ch in 'me@x.com '.split('')) {
      final at = controller.selection.baseOffset;
      controller.value = TextEditingValue(
        text: controller.text.replaceRange(at, at, ch),
        selection: TextSelection.collapsed(offset: at + 1),
      );
    }
    expect(saved.last, 'Contact #link("mailto:me@x.com")[me\\@x.com] ');
    expect(
      controller.document.blocks
          .expand((block) => block.parts)
          .where((part) => part.isAtom)
          .length,
      1,
    );
  });

  testWidgets('an #image atom renders as a real picture when bytes resolve', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: 'See #image("/assets/x.png") end',
            imageResolver: (path) async =>
                path == '/assets/x.png' ? _tinyPng : null,
          ),
        ),
      ),
    );
    await tester.pump(); // resolve the bytes future
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.textContaining('/assets/x.png'), findsNothing);
  });

  testWidgets('an #image atom falls back to a chip when bytes are missing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: 'See #image("/assets/x.png") end',
            imageResolver: (path) async => null,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('/assets/x.png'), findsOneWidget);
  });

  testWidgets('inline chips show a type-specific icon', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source:
                'a #link("mailto:me@x.com")[me\\@x.com] '
                'b #link("https://x.com")[site] '
                'c #tylog.ref-note("p")[Ann] '
                'd #tylog.ref-note("q")[Rome] '
                'e #tylog.tag("topic")',
            resolveKind: (id) => const {'p': 'person', 'q': 'place'}[id],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.alternate_email), findsOneWidget); // email
    expect(find.byIcon(AppIcons.link), findsOneWidget); // http link
    expect(find.byIcon(Icons.person_outline), findsOneWidget); // person
    expect(find.byIcon(Icons.location_on_outlined), findsOneWidget); // place
    expect(find.byIcon(Icons.tag), findsOneWidget); // tag
  });

  testWidgets(
    'event chip resolves after indexing and has readable wrapped lines',
    (tester) async {
      var indexed = false;
      const title =
          'A long calendar class title repeated over several wrapped lines with plenty of words';
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (_) {},
        onError: (e) => fail('$e'),
        onProtectedTap: (_) {},
        resolveKind: (_) => indexed ? 'event' : 'unresolved',
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (_, _) async => const [
                MentionSuggestion(id: 'class', title: title, noteKind: 'event'),
              ],
              onSelectMention: (_) async {
                indexed = true;
              },
            ),
          ),
        ),
      );
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(field);
      await tester.enterText(field, '[[Class');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(indexed, isTrue);
      // The editor toolbar has its own add button; the chip must have none.
      expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
      expect(find.byIcon(Icons.description_outlined), findsOneWidget);
      final label = tester.widget<Text>(find.text(title));
      expect(label.style?.height, greaterThanOrEqualTo(1.5));
      expect(
        tester.getSize(find.text(title)).height,
        greaterThan(label.style!.fontSize! * 2),
      );
    },
  );

  testWidgets('unresolved note chips show create styling', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source:
                '#tylog.ref-note("ghost")[Ghost] '
                '#tylog.ref-note("real")[Real]',
            resolveKind: (target) => target == 'ghost' ? 'unresolved' : 'note',
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
    expect(find.byIcon(Icons.description_outlined), findsOneWidget);
    final ghost = readLinkSpan(tester, 'Ghost');
    expect(ghost.style?.decoration, TextDecoration.underline);
    expect(ghost.style?.decorationStyle, TextDecorationStyle.dashed);
  });

  testWidgets('read view forwards tapped atom source', (tester) async {
    String? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: '#tylog.ref-note("p")[Ann]',
            onAtomTap: (source) => tapped = source,
          ),
        ),
      ),
    );

    await tapReadLink(tester, 'Ann');

    expect(tapped, startsWith('#tylog.ref-note("p")'));
  });

  testWidgets('read view atoms are inert without a tap callback', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(source: '#tylog.ref-note("p")[Ann]'),
        ),
      ),
    );

    expect(readLinkSpan(tester, 'Ann').recognizer, isNull);
    await tapReadLink(tester, 'Ann');
    await tester.pump();
  });

  testWidgets('a long note link stays on the time line and wraps in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const title = 'Automatic work logging for TyLog agents';
    final controller = AnthorumEditingController(
      source: '- 01:44 #tylog.ref-note("log")[$title]',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.pump();
    final label = find.text(title);
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText).first)
        .renderEditable;
    final at = controller.text.indexOf('01:44');
    final timeTop = editable
        .getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + 5),
        )
        .first
        .toRect()
        .shift(editable.localToGlobal(Offset.zero))
        .top;
    final labelRect = tester.getRect(label);
    // Same line as the time (not dropped below it), wrapped to two lines.
    expect(labelRect.top, lessThan(timeTop + 8));
    expect(labelRect.height, greaterThan(40));
    expect(labelRect.right, lessThanOrEqualTo(400));
  });

  testWidgets('a long read-mode link wraps after the time like text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const title = 'Automatic work logging for TyLog agents and more words';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: '- 01:44 #tylog.ref-note("log")[$title]',
          ),
        ),
      ),
    );
    await tester.pump();
    final paragraph = readParagraphWith(tester, title);
    final plain = paragraph.text.toPlainText();
    final timeBox = paragraph
        .getBoxesForSelection(
          TextSelection(
            baseOffset: plain.indexOf('01:44'),
            extentOffset: plain.indexOf('01:44') + 5,
          ),
        )
        .first;
    final start = plain.indexOf(title);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + title.length),
    );
    // Starts on the time's line and continues on the next, like words.
    expect(boxes.first.top, moreOrLessEquals(timeBox.top, epsilon: 4));
    expect(boxes.last.top, greaterThan(boxes.first.top));
  });

  testWidgets('atom labels drop importer markup escapes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: r'a #link("https://x.com")[GitHub\-репозиторий] b',
          ),
        ),
      ),
    );
    await tester.pump();
    readLinkSpan(tester, 'GitHub-репозиторий');
    expect(find.textContaining(r'\-', findRichText: true), findsNothing);
  });

  testWidgets('inline chips never overlap the surrounding text lines', (
    tester,
  ) async {
    for (final scale in [1.0, 1.3]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: AnthorumReadView(
              source:
                  'aaa bbb #link("https://x.com")[link label] ccc ddd\n\n'
                  'next paragraph line',
            ),
          ),
        ),
      );
      await tester.pump();
      final chipRect = readLinkRect(tester, 'link label');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('next'),
        ),
      );
      final plain = paragraph.text.toPlainText();
      final start = plain.indexOf('next paragraph line');
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: start,
          extentOffset: start + 'next paragraph line'.length,
        ),
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        final global = box.toRect().shift(paragraph.localToGlobal(Offset.zero));
        expect(
          chipRect.overlaps(global.deflate(0.5)),
          isFalse,
          reason: 'chip $chipRect overlaps text $global at scale $scale',
        );
      }
    }
  });

  testWidgets('inline images never overlap the following text in the editor', (
    tester,
  ) async {
    // A 10x300 image: tall enough that a strut-forced line box (~25px)
    // cannot contain it — the regression this test guards against.
    final tallPng = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 10, 300),
        Paint()..color = const Color(0xFF336699),
      );
      final image = await recorder.endRecording().toImage(10, 300);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    final controller = AnthorumEditingController(
      source: 'intro line\n\n#image("/assets/tall.png")\n\nnext paragraph line',
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
      imageResolver: (path) async => tallPng,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(); // bytes future resolves → Image mounts
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(tallPng!),
        tester.element(find.byType(AnthorumRichEditor)),
      ),
    );
    await tester.pump(); // decoded image relayouts to full height
    await tester.pump();

    final imageRect = tester.getRect(find.byType(Image));
    expect(
      imageRect.height,
      greaterThan(100),
      reason: 'image must be decoded at full size for the check to bite',
    );
    final editable = tester.allRenderObjects.whereType<RenderEditable>().single;
    final start = controller.text.indexOf('next paragraph line');
    expect(start, greaterThan(0));
    final boxes = editable.getBoxesForSelection(
      TextSelection(
        baseOffset: start,
        extentOffset: start + 'next paragraph line'.length,
      ),
    );
    expect(boxes, isNotEmpty);
    for (final box in boxes) {
      final global = box.toRect().shift(editable.localToGlobal(Offset.zero));
      expect(
        imageRect.overlaps(global.deflate(0.5)),
        isFalse,
        reason: 'image $imageRect overlaps text $global',
      );
    }
  });

  test('a mention replaces the selected trigger text in one atomic edit', () {
    // The popup used to delete "[[query" via one controller assignment and
    // insert the reference via a second — a revert firing between the two
    // left the document mangled. With replaceSelection the whole swap is a
    // single applyMagic call: one edit, one validation, one undo step.
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'seed [[Ho\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final start = controller.text.indexOf('[[Ho');
    expect(start, greaterThanOrEqualTo(0));
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + '[[Ho'.length,
    );

    controller.applyMagic(
      const MagicRequest(
        action: MagicAction.noteLink,
        id: 'home-assistant',
        value: 'Home Assistant',
        replaceSelection: true,
      ),
    );

    // The reference renders as an atom placeholder in visible text; the
    // emitted source carries the actual call.
    expect(controller.text, isNot(contains('[[Ho')));
    expect(saved.last, contains('#tylog.ref-note("home-assistant")'));
    expect(saved.last, contains('Home Assistant'));
    expect(saved.last, isNot(contains('[[Ho')));
  });

  testWidgets(
    'typing @Fer and tapping a suggestion inserts a byte-identical mention',
    (tester) async {
      String? saved;
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      final queries = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, kind) async {
                queries.add(query);
                return const [
                  MentionSuggestion(
                    id: 'FabricioMardel',
                    title: 'FabricioMardel',
                  ),
                ];
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('rich-journal-editor')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('rich-journal-editor')),
        '@Fer',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(queries, contains('Fer'));
      expect(
        find.byKey(const Key('autocomplete-mention-FabricioMardel')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('autocomplete-mention-FabricioMardel')),
      );
      await tester.pumpAndSettle();

      final expectedSnippet = applyMagicEdit(
        '@Fer',
        const TextSelection(baseOffset: 0, extentOffset: 4),
        const MagicRequest(
          action: MagicAction.mention,
          id: 'FabricioMardel',
          value: 'FabricioMardel',
        ),
      ).text;
      expect(expectedSnippet, contains('#tylog.ref-note("FabricioMardel")'));
      expect(saved, contains(expectedSnippet));
      expect(find.byKey(const Key('autocomplete-mention-list')), findsNothing);
    },
  );

  testWidgets(
    'typing [[ completes a note into a plain ref-note (no @ prefix)',
    (tester) async {
      String? saved;
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      AutocompleteTriggerKind? seenKind;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, kind) async {
                seenKind = kind;
                return const [
                  MentionSuggestion(id: 'esp32-panel', title: 'ESP32 panel'),
                  MentionSuggestion(
                    id: 'esp32',
                    title: 'esp32',
                    kind: MentionKind.concept,
                  ),
                ];
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('rich-journal-editor')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('rich-journal-editor')),
        '[[ESP',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(seenKind, AutocompleteTriggerKind.wikiLink);
      await tester.tap(
        find.byKey(const Key('autocomplete-mention-esp32-panel')),
      );
      await tester.pumpAndSettle();

      // Plain note reference — no leftover "[[" and no "@" prefix.
      expect(saved, contains('#tylog.ref-note("esp32-panel")[ESP32 panel]'));
      expect(saved, isNot(contains('[[')));
      expect(saved, isNot(contains('@')));
    },
  );

  testWidgets('typing [[Page#part links to that section', (tester) async {
    String? saved;
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            onMentionQuery: (query, kind) async => const [
              MentionSuggestion(id: 'ch5', title: 'Evaluation'),
              MentionSuggestion(
                id: 'ch5',
                title: 'Evaluation › Usability',
                heading: 'Usability',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('rich-journal-editor')),
      '[[Evaluation#us',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    await tester.tap(
      find.byKey(const Key('autocomplete-mention-ch5#Usability')),
    );
    await tester.pumpAndSettle();
    expect(
      saved,
      contains(
        '#tylog.ref-note("ch5", heading: "Usability")[Evaluation › Usability]',
      ),
    );
  });

  testWidgets('typing [[ completes an existing tag into #tylog.tag', (
    tester,
  ) async {
    String? saved;
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            onMentionQuery: (query, kind) async => const [
              MentionSuggestion(
                id: 'esp32',
                title: 'esp32',
                kind: MentionKind.concept,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('rich-journal-editor')),
      '[[esp',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    await tester.tap(find.byKey(const Key('autocomplete-mention-esp32')));
    await tester.pumpAndSettle();

    expect(saved, contains('#tylog.tag("esp32")'));
    expect(saved, isNot(contains('[[')));
  });

  // Must-reject: a benign edit adjacent to a chip keeps the chip's source
  // (accept-and-resync must never silently corrupt a protected node). The
  // audit harness additionally proves the ~0.1% residual reverts are exactly
  // the protected-altering edits.
  test('typing next to a link chip preserves the chip source', () {
    final errors = <Object>[];
    final c = AnthorumEditingController(
      source: 'see #link("https://x.com")[x] end',
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(c.dispose);
    final end = c.text.length;
    c.selection = TextSelection.collapsed(offset: end);
    c.value = TextEditingValue(
      text: c.text.replaceRange(end, end, '!'),
      selection: TextSelection.collapsed(offset: end + 1),
    );
    expect(errors, isEmpty);
    expect(
      c.document.toSource(validate: false),
      contains('#link("https://x.com")'),
      reason: 'the protected link must survive an adjacent edit',
    );
  });

  test('a link chip labelled with its own URL is shortened for display', () {
    const source =
        '#link("https://www.ispo.com/en/promotion/ispo-award-winner-peak-design'
        '-outdoor-backpack-45l?utm_medium=paid")'
        '[https://www.ispo.com/en/promotion/ispo-award-winner-peak-design'
        '-outdoor-backpack-45l?utm_medium=paid]';
    final document = AnthorumDocument.parse(source);
    final atom = document.blocks.single.parts.firstWhere((p) => p.isAtom);

    expect(atom.label, 'ispo.com/ispo-award-winner-peak-design-o…');
    expect(atom.label!.length, lessThan(48));
    // Display only — the source must survive untouched.
    expect(document.toSource(), source);
  });

  test('a short or authored link label is left alone', () {
    final short = AnthorumDocument.parse(
      '#link("https://ex.com/a")[click here]',
    );
    expect(
      short.blocks.single.parts.firstWhere((p) => p.isAtom).label,
      'click here',
    );
    // Long, but not a link: an authored body stays fully readable.
    final step = AnthorumDocument.parse(
      '#step[${'a really long authored body ' * 3}]',
    );
    expect(
      step.blocks.single.parts.firstWhere((p) => p.isAtom).label!.length,
      greaterThan(48),
    );
  });

  // The bracket grammar used to be `[^\]]*`, which stops at the first `]`
  // whatever precedes it. A title carrying `\]` therefore matched only half of
  // itself: the chip showed a truncated label ending in a stray backslash, and
  // the leftover `]` was rendered as text beside it. Three such labels in the
  // vault, in two notes.
  test('an atom label survives escaped brackets', () {
    const source =
        r'#tylog.ref-note("md-82c2")[Know in 90 Minutes \[2026 Edition\]]';

    final document = AnthorumDocument.parse(source);
    final parts = document.blocks.single.parts;

    expect(
      document.visibleText,
      '\uFFFC',
      reason: 'no stray `]` beside the chip',
    );
    expect(parts.where((part) => part.isAtom), hasLength(1));
    expect(parts.single.label, 'Know in 90 Minutes [2026 Edition]');
    expect(document.toSource(validate: false), source);
  });

  test('a passage chip shows its page and quote, not its id', () {
    const source =
        '#tylog.passage(id: "baddeley2000-p4-a3f", page: 4, quote: "the episodic \\"buffer\\"", prefix: "", suffix: "", comment: none)';

    final document = AnthorumDocument.parse(source);
    final parts = document.blocks.single.parts;

    expect(parts.where((part) => part.isAtom), hasLength(1));
    expect(parts.single.label, 'p. 4: “the episodic "buffer"”');
    expect(document.toSource(validate: false), source);
  });

  // Genuinely nested: `#link(...)[#link(...)[…]]`. One atom, not a truncated
  // one trailing a stray bracket.
  test('an atom label survives one level of nesting', () {
    const source =
        r'#link("https://a.example/x")[#link("https://b.example/y")[Image: 1]]';

    final document = AnthorumDocument.parse(source);

    expect(document.visibleText, '\uFFFC');
    expect(document.blocks.single.parts, hasLength(1));
    expect(document.toSource(validate: false), source);
  });
}

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);
