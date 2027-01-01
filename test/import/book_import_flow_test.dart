// What happens to a book while its text is still copied: the person closes the
// reader, opens another file, or opens another vault.
import 'dart:async';
import 'dart:io';

import 'package:anthorum/app_mobile/book_import_flow.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/outside_reader.dart';
import 'package:anthorum_core/anthorum_core.dart' show HighlightedBook;
import 'package:anthorum_core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';

const _book = 'packages/anthorum_core/test/fixtures/books/made-up.azw3';

class _Workspace extends StillWorkspace {
  _Workspace(super.storage) {
    index = const VaultIndex(notesByPath: {}, backlinksByTarget: {});
  }

  /// Holds the listing of a vault.
  Completer<void>? hold;

  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async => hold?.future;
}

/// Holds the writing of a book's chapters.
class _Vault extends MemoryVault {
  Completer<void>? hold;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path.startsWith('notes/books/')) await hold?.future;
    await super.writeBytes(path, bytes);
  }
}

class _Host extends FlowHost implements BookImportHost {
  _Host(super.context, super.workspace);

  @override
  VaultRegistry get vaultRegistry => _registry;
  final _registry = VaultRegistry(File('unused.json'), [
    const VaultEntry(id: 'v', name: 'My notes', path: ''),
  ], 'v');

  final opened = <String>[];

  @override
  Future<void> openPath(String path) async => opened.add(path);
  @override
  void queueCloudSync() {}
  @override
  Future<void> logReading(
    String title, {
    String? rating,
    String? url,
    String verb = '',
  }) async {}
  @override
  Future<String> newBookPage(
    Vault opened,
    HighlightedBook book,
    String source,
  ) async {
    await opened.saveNote('notes/book.typ', source);
    return 'notes/book.typ';
  }
}

void main() {
  late _Vault storage;
  late _Workspace workspace;
  late _Host host;

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  bool shown(Finder what) => what.evaluate().isNotEmpty;

  Future<BookImportFlow> read(WidgetTester tester) async {
    storage = _Vault();
    workspace = _Workspace(storage);
    addTearDown(workspace.dispose);
    host = _Host((await flowHost(tester, workspace)).context, workspace);
    final flow = BookImportFlow(host);
    unawaited(flow.openOutsideFile(_book));
    await until(tester, () => shown(find.text('Copy text to my pages')));
    await tester.pumpAndSettle();
    return flow;
  }

  final confirm = find.byKey(const ValueKey('book-import-confirm'));

  testWidgets('a reader closed during the copy does not make it fail', (
    tester,
  ) async {
    await read(tester);
    final hold = workspace.hold = Completer<void>();
    await tester.tap(find.text('Copy text to my pages'));
    await tester.pump();
    Navigator.of(host.context).pop();
    await tester.pumpAndSettle();
    expect(find.byType(OutsideReaderScreen), findsNothing);
    workspace.hold = null;
    hold.complete();
    await until(tester, () => shown(confirm));
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await until(
      tester,
      () => host.opened.isNotEmpty || shown(find.byType(SnackBar)),
    );
    expect(find.textContaining('Could not import'), findsNothing);
    expect(host.opened, ['notes/book.typ']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a file opened during the copy stays open, and the progress '
      'goes away', (tester) async {
    await read(tester);
    await tester.tap(find.text('Copy text to my pages'));
    await until(tester, () => shown(confirm));
    await tester.pumpAndSettle();
    final hold = storage.hold = Completer<void>();
    await tester.tap(confirm);
    await until(tester, () => shown(find.text('Importing')));
    unawaited(
      Navigator.of(host.context).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Another book')),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    hold.complete();
    await until(tester, () => host.opened.isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Another book'), findsOneWidget);
    expect(find.text('Importing', skipOffstage: false), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a book is not kept across two vaults', (tester) async {
    await read(tester);
    await tester.tap(find.text('Keep in My notes'));
    await tester.pump();
    final other = MemoryVault();
    workspace.vault = Vault.withStorage(other);
    final keep = find.byKey(const ValueKey('outside-keep'));
    await until(
      tester,
      () => !shown(keep) || tester.widget<FilledButton>(keep).onPressed != null,
    );
    expect(find.text('Not saved yet'), findsOneWidget);
    expect(find.textContaining('another box was opened'), findsOneWidget);
    expect(storage.files, isEmpty);
    expect(other.files, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a box opened while the book is written gets nothing of it', (
    tester,
  ) async {
    await read(tester);
    final hold = workspace.hold = Completer<void>();
    await tester.tap(find.text('Keep in My notes'));
    await until(tester, () => storage.files.isNotEmpty);
    final book = storage.files.length;
    final other = MemoryVault();
    workspace.vault = Vault.withStorage(other);
    hold.complete();
    await until(
      tester,
      () => shown(find.textContaining('another box was opened')),
    );
    expect(storage.files, hasLength(book));
    expect(other.files, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
