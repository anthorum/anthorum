import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/android_updater.dart';
import 'package:anthorum/desktop_updater.dart';

void main() {
  group('updateCheckDue', () {
    final now = DateTime.utc(2026, 12, 15, 8);

    test('is due when never checked or the clock went back', () {
      expect(updateCheckDue(null, now), isTrue);
      expect(updateCheckDue(now.add(const Duration(hours: 1)), now), isTrue);
    });

    test('waits about a day between automatic checks', () {
      expect(
        updateCheckDue(now.subtract(const Duration(hours: 2)), now),
        isFalse,
      );
      expect(updateCheckDue(now.subtract(autoCheckInterval), now), isTrue);
    });
  });

  group('apkProblem', () {
    ApkFacts facts({
      String package = 'org.anthorum.app',
      int versionCode = 216,
      bool sameSigner = true,
    }) => (
      package: package,
      versionCode: versionCode,
      installedVersionCode: 215,
      sameSigner: sameSigner,
    );

    test('accepts a newer build of this package with the same key', () {
      expect(apkProblem(facts()), isNull);
    });

    test('refuses another package, another key or an older build', () {
      expect(
        apkProblem(facts(package: 'org.example.app')),
        contains('org.example.app'),
      );
      expect(apkProblem(facts(sameSigner: false)), contains('different key'));
      expect(apkProblem(facts(versionCode: 215)), contains('not newer'));
    });
  });

  test('the release APK is found with GitHub\'s digest', () {
    final digest = 'b' * 64;
    final info = parseLatestRelease(
      jsonEncode({
        'tag_name': 'v0.39.0+216',
        'assets': [
          {
            'name': 'anthorum-android.apk',
            'browser_download_url': 'https://example.org/anthorum-android.apk',
            'digest': 'sha256:$digest',
          },
        ],
      }),
      currentVersion: '0.38.9+215',
      asset: androidAsset,
    )!;
    expect(info.version, '0.39.0+216');
    expect(info.zipUrl, 'https://example.org/anthorum-android.apk');
    expect(info.digest, digest);
    // No .sha256 file in the release: the stable URL, so GitHub's digest is used.
    expect(
      info.digestUrl,
      'https://github.com/berlogabob/TypstSeq/releases/latest/download/anthorum-android.apk.sha256',
    );
  });
}
