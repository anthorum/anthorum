import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macOS stays unsandboxed until persistent bookmarks are supported', () {
    for (final name in ['Release', 'DebugProfile']) {
      final plist = File('macos/Runner/$name.entitlements').readAsStringSync();
      final sandbox = RegExp(
        r'<key>com\.apple\.security\.app-sandbox</key>\s*<(true|false)\s*/>',
      ).allMatches(plist).toList();
      expect(sandbox, hasLength(1), reason: name);
      expect(sandbox.single.group(1), 'false', reason: name);
    }
  });

  test('Android keeps headless Room and the Dart entrypoint reachable', () {
    expect(
      File('android/app/proguard-rules.pro').readAsStringSync(),
      contains(
        '-keep class * extends androidx.room.RoomDatabase { <init>(); }',
      ),
    );
    expect(
      File('lib/main.dart').readAsStringSync(),
      contains("import 'vault_service.dart';"),
    );
    expect(
      File('lib/vault_service.dart').readAsStringSync(),
      contains(
        "@pragma('vm:entry-point')\nFuture<void> vaultServiceMain([List<String> args = const []])",
      ),
    );
  });

  test('debug is isolated and profile uses optional release signing', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final debug = gradle.substring(
      gradle.indexOf('        debug {'),
      gradle.indexOf('        release {'),
    );
    final profile = gradle.substring(
      gradle.indexOf('        getByName("profile") {'),
      gradle.indexOf('\ndependencies {'),
    );
    final release = gradle.substring(
      gradle.indexOf('        release {'),
      gradle.indexOf('        // Sign profile builds'),
    );
    expect(debug, contains('?: ".debug"'));
    expect(debug, contains('tylogDebugSuffix'));
    expect(
      profile,
      contains(
        'if (keystorePropertiesFile.exists()) {\n                signingConfig = signingConfigs.getByName("release")',
      ),
    );
    final profileVariant = gradle.substring(
      gradle.indexOf('androidComponents {'),
      gradle.indexOf('\ndependencies {'),
    );
    expect(profileVariant, contains('findProperty("tylogProfileSuffix")'));
    expect(
      profileVariant,
      contains('onVariants(selector().withBuildType("profile"))'),
    );
    expect(
      profileVariant,
      contains('variant.applicationId.set("org.anthorum.app" + profileSuffix)'),
    );
    expect(profile, isNot(contains('".debug"')));
    expect(profile, isNot(contains('".profiletest"')));
    expect(
      release,
      contains('findProperty("tylogProfileSuffix") == ".profiletest"'),
    );
    expect(release, contains('applicationIdSuffix = ".profiletest"'));
    expect(release, contains('if (!keystorePropertiesFile.exists())'));
  });

  test('release builds ARM64 and refreshes the indexer only on macOS', () {
    final makefile = File('Makefile').readAsStringSync();
    final workflow = File('.github/workflows/release.yml').readAsStringSync();
    for (final source in [makefile, workflow]) {
      final builds = RegExp(
        r'flutter build apk --release[^\n]*',
      ).allMatches(source);
      expect(builds, isNotEmpty);
      for (final build in builds) {
        expect(build.group(0), contains('--target-platform android-arm64'));
      }
    }
    expect(makefile, contains('install-indexer:\n'));
    // The binary is compiled beside the old one, moved over it, and the
    // LaunchAgent is registered again: macOS refuses the first start of a
    // replaced binary under a job registered with the old one (W55.T118).
    expect(
      makefile,
      contains(
        'cd packages/anthorum_core && dart compile exe bin/anthorum.dart -o "\$(HOME)/.local/bin/anthorum.new"',
      ),
    );
    expect(
      makefile,
      contains(
        'mv -f "\$(HOME)/.local/bin/anthorum.new" "\$(HOME)/.local/bin/anthorum"',
      ),
    );
    expect(makefile, contains('launchctl bootout gui/'));
    expect(makefile, contains('launchctl bootstrap gui/'));
    expect(
      makefile,
      contains('rsync -a --delete typst/ "\$(ANTHORUM_MACHINE_DIR)/typst/"'),
    );
    expect(
      makefile,
      contains(
        'launchctl kickstart gui/\$\$(id -u)/org.anthorum.indexer || true',
      ),
    );
    expect(
      makefile,
      contains(
        '\$(MAKE) build-android\n\t@if [ "\$\$(uname -s)" = Darwin ]; then \$(MAKE) install-indexer; fi',
      ),
    );
    final assertion = File('tool/assert_source_built.sh').readAsStringSync();
    expect(assertion, contains('grep -qx "\$platform" "\$stamp"'));
    expect(assertion, isNot(contains('armeabi-v7a')));
    expect(assertion, contains('libtypst_flutter.so'));
    expect(assertion, contains('unexpected Android .so'));
  });

  test('Android JNI symbols match the Kotlin class that declares them', () {
    // A Rust `Java_<package>_<Class>_<method>` export must name the Kotlin
    // class's package, or the call throws UnsatisfiedLinkError and P2P reports
    // "not included in this build" (0.42.0 after the app ID rename).
    final rust = File(
      'packages/typst_flutter/rust/src/lib.rs',
    ).readAsStringSync();
    final symbols = RegExp(
      r'fn (Java_\w+)\(',
    ).allMatches(rust).map((m) => m.group(1)!).toList();
    expect(symbols, isNotEmpty);
    final declared = <String>{};
    for (final file
        in Directory('android/app/src/main/kotlin')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.kt'))) {
      final text = file.readAsStringSync();
      final package = RegExp(
        r'^package ([\w.]+)',
        multiLine: true,
      ).firstMatch(text)?.group(1);
      if (package == null) continue;
      final className = file.uri.pathSegments.last.replaceAll('.kt', '');
      for (final m in RegExp(r'external fun (\w+)\(').allMatches(text)) {
        declared.add(
          'Java_${package.replaceAll('.', '_')}_${className}_${m.group(1)}',
        );
      }
    }
    for (final symbol in symbols) {
      expect(declared, contains(symbol), reason: symbol);
    }
  });

  test('every release build passes the address of error reports', () {
    var builds = 0;
    for (final path in [
      '.github/workflows/play.yml',
      '.github/workflows/release.yml',
      '.github/workflows/linux.yml',
      'tool/mac_build.sh',
    ]) {
      // The stock app of linux.yml is not ours.
      final source = File(path)
          .readAsStringSync()
          .split('\n  stock-app:')
          .first
          .replaceAll('\\\n', '');
      for (final build in RegExp(
        r'flutter build \w+ [^\n]*--release[^\n]*',
      ).allMatches(source)) {
        builds++;
        expect(
          build.group(0),
          contains('--dart-define=ANTHORUM_REPORTS_LINK='),
          reason: path,
        );
      }
    }
    expect(builds, 6);
    // A called workflow sees the secret only when the caller hands it over.
    final release = File('.github/workflows/release.yml').readAsStringSync();
    for (final called in ['play', 'linux']) {
      expect(
        release,
        contains(
          '$called.yml\n    with:\n      release: true\n    secrets: inherit',
        ),
      );
    }
  });
}
