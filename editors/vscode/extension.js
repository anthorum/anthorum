// Anthorum for VS Code: starts `anthorum lsp` (docs/editors.md) for Typst files.
// The server does the work; this file finds it, starts it and adds its commands.
const path = require('node:path');
const vscode = require('vscode');
const { LanguageClient } = require('vscode-languageclient/node');
const server = require('./server');

const DAY = 24 * 60 * 60 * 1000;
let client;
let log;
/** The server downloaded after another one failed: used until the settings change. */
let instead;

async function activate(context) {
  log = vscode.window.createOutputChannel('Anthorum', { log: true });
  const restart = () => again(context).catch((error) => failed(context, error));
  context.subscriptions.push(
    log,
    vscode.commands.registerCommand('anthorum.restart', restart),
    vscode.workspace.onDidChangeConfiguration((e) => {
      if (!e.affectsConfiguration('anthorum.server')) return;
      instead = undefined;
      restart();
    }),
  );
  const vaults = await vscode.workspace.findFiles(
    '{.anthorum/settings.json,.tylog/settings.json,_system/anthorum.typ,_system/tylog.typ}', null, 1);
  await vscode.commands.executeCommand('setContext', 'anthorum.vault', vaults.length > 0);
  try {
    await start(context);
  } catch (error) {
    failed(context, error);
  }
}

const storageOf = (context) => path.join(context.globalStorageUri.fsPath, 'server');

/** One start or stop at a time: two settings changed at once would start two servers. */
let turn = Promise.resolve();
function again(context) {
  const next = turn.then(async () => {
    await stop();
    await start(context);
  });
  turn = next.catch(() => {});
  return next;
}

async function start(context) {
  const settings = vscode.workspace.getConfiguration('anthorum.server');
  const storage = storageOf(context);
  const command = instead ?? server.find({ setting: settings.get('path'), storage });
  if (!command) {
    offerDownload(context, "Anthorum's Typst server is not on this computer yet.");
    return;
  }
  const args = ['lsp'];
  if (settings.get('syntaxOnly')) args.push('--syntax-only');
  if (settings.get('offline')) args.push('--offline');
  log.info(`Starting ${command} ${args.join(' ')}`);
  client = new LanguageClient('anthorum', 'Anthorum', { command, args }, {
    documentSelector: [{ scheme: 'file', language: 'typst' }],
    outputChannel: log,
    middleware: { executeCommand },
  });
  await client.start();
  if (command === server.downloaded(storage)?.file) update(context, storage);
}

async function stop() {
  const old = client;
  client = undefined;
  // A server that never started can't stop.
  await old?.dispose().catch(() => {});
}

/** The page on screen, or the title of a new note, goes with the command. */
async function executeCommand(command, args, next) {
  if (command === 'anthorum.newNote' && !args.length) {
    const title = await vscode.window.showInputBox({ prompt: 'Title of the new note' });
    if (title === undefined) return undefined;
    args = [title];
  } else if (['anthorum.preview', 'anthorum.export', 'anthorum.heal'].includes(command)) {
    // The button in the title bar sends the page's address, the palette nothing.
    const uri = args[0] instanceof vscode.Uri ? args[0] : vscode.window.activeTextEditor?.document.uri;
    args = uri ? [uri.toString()] : [];
  }
  try {
    return await next(command, args);
  } catch (error) {
    vscode.window.showErrorMessage(`Anthorum: ${error.message}`);
    return undefined;
  }
}

function failed(context, error) {
  log.error(error);
  offerDownload(context, `Anthorum's Typst server did not start: ${error.message}`);
}

async function offerDownload(context, message) {
  if (!server.assetName()) {
    vscode.window.showWarningMessage(`${message} There is no download for this kind of computer.`);
    return;
  }
  const answer = await vscode.window.showInformationMessage(message, 'Download', 'Settings');
  if (answer === 'Settings') {
    vscode.commands.executeCommand('workbench.action.openSettings', 'anthorum.server');
  } else if (answer === 'Download') {
    try {
      await vscode.window.withProgress(
        { location: vscode.ProgressLocation.Notification, title: 'Downloading the Anthorum server' },
        async () => { instead = await server.download(storageOf(context)); });
      await context.globalState.update('looked', Date.now());
      await again(context);
    } catch (error) {
      log.error(error);
      vscode.window.showErrorMessage(`Anthorum: ${error.message}`);
    }
  }
}

/** Once a day the downloaded server is made the newest; it counts from the next start. */
async function update(context, storage) {
  server.tidy(storage);
  if (Date.now() - context.globalState.get('looked', 0) < DAY) return;
  try {
    await context.globalState.update('looked', Date.now());
    await server.download(storage);
  } catch (error) {
    log.warn(`No newer server: ${error.message}`);
  }
}

module.exports = { activate, deactivate: stop };
