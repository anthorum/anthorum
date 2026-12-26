import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_openlabtwin/src/olt_client.dart';
import 'package:anthorum_openlabtwin/src/olt_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

class _Store implements OltSessionStore {
  String? value;
  @override
  Future<void> delete() async => value = null;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('olt_page'));
  tearDown(() => deleteTempDir(dir));

  Future<void> open(WidgetTester tester, OltClient client) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: OltSection(client: client, directory: () async => dir),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OpenLabTwin'));
    await settleUntil(
      tester,
      () => find.text('Never refreshed').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 100),
    );
  }

  testWidgets('says in words why no code was sent, then signs in', (
    tester,
  ) async {
    var answer = const OltResponse(502, '<html>Bad gateway</html>');
    final client = OltClient(
      store: _Store(),
      request: (_, _, _, _) async => answer,
    );
    await open(tester, client);
    expect(find.text('Signed out'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'ana@example.org');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Try again later'), findsOneWidget);
    expect(find.textContaining('html'), findsNothing);

    answer = OltResponse(
      200,
      jsonEncode({
        'access_token': 'a',
        'refresh_token': 'r',
        'expires_in': 3600,
        'user': {'email': 'ana@example.org'},
      }),
    );
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Signed in as ana@example.org'), findsOneWidget);
  });

  testWidgets('an answer after the page closed changes nothing', (
    tester,
  ) async {
    final answer = Completer<OltResponse>();
    final client = OltClient(
      store: _Store(),
      request: (_, _, _, _) => answer.future,
    );
    await open(tester, client);
    await tester.tap(find.text('Sign in'));
    await tester.pumpWidget(const SizedBox());
    answer.complete(const OltResponse(500, '{}'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
