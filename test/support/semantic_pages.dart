import 'package:anthorum/retrieval/vault_pages.dart';

/// The pages of a made-up vault for search by meaning; the text is the stamp.
class FakePages {
  final sources = <String, String>{};

  /// The pages that were read, in order.
  final read = <String>[];
  bool open = true;

  /// Whether the folder can be read when no page is in it.
  bool reachable = false;

  VaultPages? call() => !open
      ? null
      : (
          stamps: {...sources},
          read: (paths) async {
            read.addAll(paths);
            return {
              for (final path in paths)
                path: (
                  title: pageTitle(path),
                  text: sources[path]!,
                  stamp: sources[path],
                ),
            };
          },
          gone: (paths) async => reachable && !paths.any(sources.containsKey),
        );
}

String pageTitle(String path) => path.split('/').last.replaceFirst('.typ', '');
