/// The repo map of the Developer extension. How a map is made is in
/// anthorum_core (`repo_map.dart`), for the command line too.
library;

import 'package:anthorum_ui/repo_maps.dart';

import 'src/repo_map_flow.dart';

class RepoMapExtension extends RepoMapPart {
  const RepoMapExtension();

  @override
  String get id => 'repo-map';

  @override
  RepoMaps start(RepoMapHost host) => RepoMapFlow(host);
}
