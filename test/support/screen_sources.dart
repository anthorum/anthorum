import 'dart:io';

/// The Dart files that draw the app: `lib/`, and the packages that hold its
/// shared UI and its extensions. A check of the app's own code reads these.
List<File> screenSources() => [
  for (final folder in [
    Directory('lib'),
    for (final package in Directory('packages').listSync())
      if (_draws(package.uri.pathSegments.lastWhere((s) => s.isNotEmpty)))
        Directory('${package.path}/lib'),
  ])
    if (folder.existsSync())
      for (final file in folder.listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart')) file,
];

bool _draws(String package) =>
    package.startsWith('anthorum_') && package != 'anthorum_core';
