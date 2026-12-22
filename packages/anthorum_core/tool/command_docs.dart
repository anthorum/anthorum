// Usage: dart run tool/command_docs.dart   (in packages/anthorum_core)
// Writes docs/commands.md and the tool table of docs/mcp.md.
import 'dart:io';

import 'package:anthorum_core/src/command_docs.dart';

import '../bin/mcp.dart' show mcpTools;

void main() {
  File('../../docs/commands.md').writeAsStringSync(commandsMarkdown());
  final mcp = File('../../docs/mcp.md');
  mcp.writeAsStringSync(withMcpToolTable(mcp.readAsStringSync(), mcpTools));
}
