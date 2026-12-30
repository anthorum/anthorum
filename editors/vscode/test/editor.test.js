// Runs inside VS Code (run.js starts it).
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vscode = require('vscode');

async function until(what, look) {
  for (let n = 0; n < 120; n++) {
    const found = await look();
    if (found) return found;
    await new Promise((done) => setTimeout(done, 250));
  }
  throw new Error(`Waited 30 s for ${what}`);
}

exports.run = async () => {
  const vault = vscode.workspace.workspaceFolders[0].uri.fsPath;
  const open = async (name) => {
    const doc = await vscode.workspace.openTextDocument(path.join(vault, name));
    return vscode.window.showTextDocument(doc);
  };
  const editor = await open('notes/Trip.typ');
  const { uri } = editor.document;
  assert.equal(editor.document.languageId, 'typst');
  const messages = () => vscode.languages.getDiagnostics(uri).map((d) => d.message).join('\n');
  const at = (word) => editor.document.positionAt(editor.document.getText().indexOf(word) + 1);

  await until('the dead link', () => messages().includes('ship'));

  const places = await vscode.commands.executeCommand('vscode.executeDefinitionProvider', uri, at('boat"'));
  assert.match((places[0].uri ?? places[0].targetUri).fsPath, /Boat\.typ$/);

  const end = editor.document.lineAt(editor.document.lineCount - 1).range.end;
  await editor.edit((e) => e.insert(end, '\n#lorem(\n'));
  await until("Typst's own error", () => /unclosed/i.test(messages()));
  await vscode.commands.executeCommand('undo');
  await until('the error to go', () => !/unclosed/i.test(messages()));

  // As typed: VS Code closes `[[` itself.
  const last = editor.document.lineAt(editor.document.lineCount - 1).range.end;
  editor.selection = new vscode.Selection(last, last);
  await vscode.commands.executeCommand('type', { text: '[' });
  await vscode.commands.executeCommand('type', { text: '[' });
  const cursor = editor.selection.active;
  const list = await vscode.commands.executeCommand('vscode.executeCompletionItemProvider', uri, cursor);
  const boat = list.items.find((i) => i.label === 'Boat');
  const range = boat.range.replacing ?? boat.range;
  await editor.edit((e) => e.replace(range, boat.insertText.value ?? boat.insertText));
  assert.equal(editor.document.lineAt(cursor.line).text, '#anthorum.ref-note("boat")[Boat]');
  await editor.document.save();

  await vscode.commands.executeCommand('anthorum.export');
  assert.equal(fs.readFileSync(path.join(vault, 'notes/Trip.pdf')).subarray(0, 4).toString(), '%PDF');

  await vscode.commands.executeCommand('anthorum.newNote', 'Packing list');
  await until('the new note', () => /Packing list\.typ$/.test(vscode.window.activeTextEditor?.document.fileName ?? ''));

  await vscode.commands.executeCommand('anthorum.today');
  await until("today's page", () => /daily/.test(vscode.window.activeTextEditor?.document.fileName ?? ''));

  await vscode.commands.executeCommand('anthorum.restart');
  await open('notes/Trip.typ');
  await until('the dead link after a restart', () => messages().includes('ship'));
};
