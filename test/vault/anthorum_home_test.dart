@TestOn('linux')
library;

import 'dart:io';

import 'package:anthorum/cli_setup.dart';
import 'package:anthorum_core/anthorum_core.dart' show AppPaths;
import 'package:anthorum_ui/anthorum_home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../support/temp_dir.dart';

/// Sends every file and folder outside [root] into [root], so the home folder
/// of the person who runs the test stays as it is.
final class _Redirected extends IOOverrides {
  _Redirected(this.root);

  final String root;

  String _at(String path) => path.startsWith(root) ? path : '$root$path';

  @override
  File createFile(String path) => super.createFile(_at(path));

  @override
  Directory createDirectory(String path) => super.createDirectory(_at(path));

  @override
  Link createLink(String path) => super.createLink(_at(path));

  @override
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) =>
      super.fseGetTypeSync(_at(path), followLinks);
}

/// The first start on a computer: nothing is written before the person has
/// picked a folder, then the settings live in it. One test, because the app
/// settles its folder once. Linux only: there the choice is kept in a file.
void main() {
  test(
    'the Anthorum folder waits for the choice, then holds the settings',
    () async {
      final root = await Directory.systemTemp.createTemp('anthorum_home_');
      addTearDown(() => deleteTempDir(root));
      addTearDown(AppPaths.reset);
      AppPaths.reset();
      await IOOverrides.runWithIOOverrides(() async {
        final home = Platform.environment['HOME']!;
        final config =
            Platform.environment['XDG_CONFIG_HOME'] ?? '$home/.config';

        PathProviderPlatform.instance = _NoDocuments();
        prepareAnthorumHome();
        expect(AnthorumHome.active, isTrue);
        expect(AnthorumHome.homeChoicePending, isTrue);
        expect(AnthorumHome.defaultFolder, '$home/Documents/Anthorum');

        // A plugin that asks early waits and makes no folder.
        var answered = false;
        final early = getApplicationSupportDirectory().whenComplete(
          () => answered = true,
        );
        await pumpEventQueue();
        expect(answered, isFalse);
        expect(Directory('$home/Documents/Anthorum').existsSync(), isFalse);

        await settleAnthorumHome('/data/My Anthorum');
        expect(AnthorumHome.homeChoicePending, isFalse);
        expect(AnthorumHome.moveWarning, isNull);
        expect(
          File('$config/anthorum/home').readAsStringSync().trim(),
          '/data/My Anthorum',
        );
        expect((await early).path, endsWith('/data/My Anthorum/System'));
        expect((await appSupportDirectory()).existsSync(), isTrue);
        if (Platform.isLinux) {
          expect(
            (await getApplicationDocumentsDirectory()).path,
            endsWith('$home/Documents'),
          );
        }
        expect((await registryDirectory()).path, (await early).path);
        expect(
          (await getApplicationCacheDirectory()).path,
          endsWith('/data/My Anthorum/System/cache'),
        );

        // A test run brings no command-line tool: nothing is installed.
        await installBundledCli();
        expect(Directory('/data/My Anthorum/System/bin').existsSync(), isFalse);

        // The default folder needs no note of where it is.
        await settleAnthorumHome(AnthorumHome.defaultFolder);
        expect(File('$config/anthorum/home').existsSync(), isFalse);
        expect(
          (await appSupportDirectory()).path,
          endsWith('$home/Documents/Anthorum/System'),
        );
      }, _Redirected(root.path));
    },
    skip:
        Platform.environment.containsKey('ANTHORUM_HOME') ||
            Platform.environment.containsKey('ANTHORUM_APP_DIR')
        ? 'the folder is set from outside'
        : false,
  );
}

/// A small Linux without xdg-user-dirs.
class _NoDocuments extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => null;
}
