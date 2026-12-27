/// The paper page of a PDF in the vault, where its highlights go.
library;

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/values.dart';

import '../vault.dart';
import '../workspace_controller.dart';

/// Makes the paper page of the PDF at [path] and gives the page's path.
Future<String> createPaperPage(
  WorkspaceController workspace,
  Vault vault,
  String path,
) async {
  final title = path.split('/').last.replaceFirst(RegExp(r'\.[^.]*$'), '');
  final page = await workspace.createPage(
    title,
    kind: 'paper',
    exclusive: true,
  );
  final attached = await workspace.mutateNote(
    page,
    (source) =>
        '${source.trimRight()}\n\n#$helperName.attachment(${typstString('/$path')}, kind: "file")[PDF]\n',
  );
  if (!attached) throw StateError('Could not attach PDF to its paper page');
  return page;
}
