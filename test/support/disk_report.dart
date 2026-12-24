import 'package:anthorum/widgets/disk_space_page.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _mb = 1000 * 1000;

/// A made-up folder with two projects, a cache and some films.
DiskReport demoDiskReport() => (
  scan: buildDiskTree(
    'demo',
    listerOf(const [
      (path: 'app/pubspec.yaml', size: 1000),
      (path: 'app/lib/main.dart', size: 100 * _mb),
      (path: 'app/build/app.apk', size: 3800 * _mb),
      (path: 'app/.dart_tool/kernel', size: 1100 * _mb),
      (path: 'engine/Cargo.toml', size: 1000),
      (path: 'engine/target/debug', size: 400 * _mb),
      (path: 'bot/__pycache__/bot.pyc', size: 700 * _mb),
      (path: 'films/summer.mov', size: 2300 * _mb),
      (path: 'Downloads/tool.dmg', size: 200 * _mb),
    ]),
  ),
  disk: (free: 14000 * _mb, total: 460000 * _mb),
);
