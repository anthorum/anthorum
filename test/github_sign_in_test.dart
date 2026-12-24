import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/github/github_auth.dart';
import 'package:anthorum/github/github_client.dart';
import 'package:anthorum/widgets/settings/github_sign_in.dart';

class FakeAuth extends GitHubAuth {
  String? value;
  @override
  Future<String?> token() async => value;
  @override
  Future<void> clear() async => value = null;
  @override
  Future<DeviceCodeResponse> requestDeviceCode() async =>
      const DeviceCodeResponse(
        deviceCode: 'device',
        userCode: 'ABCD',
        verificationUri: 'https://example.test',
        expiresIn: 60,
        interval: 1,
      );
  @override
  Future<String> pollForToken(
    DeviceCodeResponse code, {
    bool Function()? isCancelled,
  }) async => value = 'token';
}

class MissingClientAuth extends FakeAuth {
  @override
  Future<DeviceCodeResponse> requestDeviceCode() async =>
      throw const GitHubDeviceFlowError('GITHUB_CLIENT_ID is not configured');
}

class FakeClient extends GitHubClient {
  @override
  Future<Map<String, dynamic>> currentUser() async => {'login': 'octocat'};
}

void main() {
  testWidgets('signed-in state fits a phone width', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = FakeAuth()..value = 'token';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GitHubSignIn(
            auth: auth,
            resolveToken: () async => null,
            client: (_) => FakeClient(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('GitHub: octocat'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a connection it says so in plain words', (tester) async {
    const words = 'Could not reach GitHub. Check your internet connection.';
    // Signed in before, and signing in now.
    for (final signedIn in [true, false]) {
      final auth = _OfflineAuth()..value = signedIn ? 'token' : null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GitHubSignIn(
              key: ValueKey(signedIn),
              auth: auth,
              resolveToken: () async => null,
              client: (_) => _OfflineClient(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (!signedIn) {
        expect(find.text(words), findsNothing);
        await tester.tap(find.text('Sign in with GitHub'));
        await tester.pumpAndSettle();
      }
      expect(find.text(words), findsOneWidget);
      expect(find.textContaining('SocketException'), findsNothing);
    }
  });

  testWidgets('missing client ID has a helpful message', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GitHubSignIn(
            auth: MissingClientAuth(),
            resolveToken: () async => null,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Sign in with GitHub'));
    await tester.pump();
    expect(
      find.text(
        'Phone sign-in is not set up in this build. Public repos work without signing in.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'the code stays up until GitHub accepts it; the button copies it and '
    'opens GitHub (EXT.2)',
    (tester) async {
      final auth = _WaitingAuth();
      final opened = <Uri>[];
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GitHubSignIn(
              auth: auth,
              resolveToken: () async => null,
              client: (_) => FakeClient(),
              openUrl: (uri) async {
                opened.add(uri);
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Sign in with GitHub'));
      await tester.pumpAndSettle();
      // Nothing opens on its own: the code is readable first.
      expect(opened, isEmpty);
      expect(find.text('ABCD'), findsOneWidget);
      await tester.tap(find.text('Copy and open GitHub'));
      await tester.pumpAndSettle();
      expect(copied, 'ABCD');
      expect(opened, [Uri.parse('https://example.test')]);
      expect(find.textContaining('Code copied'), findsOneWidget);
      expect(find.text('ABCD'), findsOneWidget);

      auth.accept();
      await tester.pumpAndSettle();
      expect(find.text('ABCD'), findsNothing);
      expect(find.text('GitHub: octocat'), findsOneWidget);
      await tester.tap(find.text('Sign out'));
      await tester.pump();
      expect(find.text('Sign in with GitHub'), findsOneWidget);
    },
  );

  testWidgets('Cancel closes the code and stops waiting, with no error', (
    tester,
  ) async {
    final auth = _WaitingAuth();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GitHubSignIn(auth: auth, resolveToken: () async => null),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Sign in with GitHub'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(auth.cancelled(), isTrue);
    auth.poll.completeError(const GitHubDeviceFlowError('cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('ABCD'), findsNothing);
    expect(find.textContaining('failed'), findsNothing);
    expect(find.text('Sign in with GitHub'), findsOneWidget);
  });
}

/// Polls until the test accepts the code (or cancels).
class _WaitingAuth extends FakeAuth {
  final poll = Completer<String>();
  bool Function() cancelled = () => false;
  void accept() => poll.complete(value = 'token');
  @override
  Future<String> pollForToken(
    DeviceCodeResponse code, {
    bool Function()? isCancelled,
  }) {
    cancelled = isCancelled ?? cancelled;
    return poll.future;
  }
}

const _offline = SocketException('Failed host lookup');

class _OfflineAuth extends FakeAuth {
  @override
  Future<DeviceCodeResponse> requestDeviceCode() async => throw _offline;
}

class _OfflineClient extends FakeClient {
  @override
  Future<Map<String, dynamic>> currentUser() async => throw _offline;
}
