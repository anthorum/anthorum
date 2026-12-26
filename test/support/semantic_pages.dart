import 'package:anthorum/retrieval/vault_pages.dart';

/// The pages of a made-up vault for search by meaning; the text is the stamp.
class FakePages {
  final sources = <String, String>{};

  /// The pages that were read, in order.
  final read = <String>[];
  bool open = true;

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
        );
}

String pageTitle(String path) => path.split('/').last.replaceFirst('.typ', '');
