// Opens a real VS Code on a made-up vault and runs editor.test.js in it.
//   ANTHORUM=/path/to/anthorum npm run test:editor
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { runTests } = require('@vscode/test-electron');

const vault = fs.mkdtempSync(path.join(os.tmpdir(), 'vault-'));
const put = (name, text) => {
  fs.mkdirSync(path.dirname(path.join(vault, name)), { recursive: true });
  fs.writeFileSync(path.join(vault, name), text);
};
put('.anthorum/settings.json', '{}');
put('.vscode/settings.json', JSON.stringify({ 'anthorum.server.path': path.resolve(process.env.ANTHORUM) }));
fs.cpSync(path.resolve(__dirname, '../../../typst/anthorum'), path.join(vault, '_system/anthorum'), { recursive: true });
put('_system/anthorum.typ', '#import "anthorum/lib.typ": *\n');
const note = (id, title, text) => `#import "/_system/anthorum.typ" as anthorum
#show: anthorum.note.with(id: "${id}", title: "${title}", kind: "note")

${text}
`;
put('notes/Boat.typ', note('boat', 'Boat', 'A made-up boat.'));
put('notes/Trip.typ', note('trip', 'Trip', 'We take the #anthorum.ref-note("boat")[Boat], not the #anthorum.ref-note("ship")[Ship].'));

runTests({
  version: process.env.VSCODE_VERSION || 'stable',
  extensionDevelopmentPath: path.resolve(__dirname, '..'),
  extensionTestsPath: path.join(__dirname, 'editor.test.js'),
  launchArgs: [vault, '--disable-extensions', '--disable-workspace-trust'],
}).then(
  () => fs.rmSync(vault, { recursive: true, force: true }),
  (error) => {
    console.error(error);
    process.exit(1);
  },
);
