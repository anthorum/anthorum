const assert = require('node:assert');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { test } = require('node:test');
const { INITIAL, Registry } = require('vscode-textmate');
const oniguruma = require('vscode-oniguruma');
const server = require('../server');

const exe = process.platform === 'win32' ? 'anthorum.exe' : 'anthorum';
const temp = (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'anthorum-vscode-'));
  t.after(() => fs.rmSync(folder, { recursive: true, force: true }));
  return folder;
};
const put = (file, text = '') => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text, { mode: 0o755 });
  return file;
};

test('setting, then PATH, then the app, then the download', (t) => {
  const home = temp(t);
  const storage = path.join(home, 'storage');
  const env = { PATH: path.join(home, 'path') };
  const look = (setting) => server.find({ setting, storage, env, home });
  assert.equal(look(), undefined);
  const got = put(path.join(storage, 'v1', exe));
  assert.equal(look(), undefined, 'half a download does not count');
  put(path.join(storage, 'current'), 'v1');
  assert.equal(look(), got);
  const app = put(path.join(home, '.local', 'bin', exe));
  assert.equal(look(), app);
  const onPath = put(path.join(home, 'path', exe));
  assert.equal(look(), onPath);
  assert.equal(look('/my/anthorum'), '/my/anthorum');
  assert.equal(look('~/my/anthorum'), path.join(home, 'my/anthorum'));
});

test('downloads, refuses a broken file, keeps the version that works', async (t) => {
  const storage = path.join(temp(t), 'storage');
  const from = temp(t);
  put(path.join(from, exe), 'one');
  put(path.join(from, 'anthorum-engine'), 'engine');
  const archive = path.join(temp(t), 'cli.tar.gz');
  execFileSync('tar', ['-czf', archive, '-C', from, '.']);
  const bytes = fs.readFileSync(archive);
  const release = {
    tag_name: 'v1.0.0+1',
    assets: [{ name: 'cli.tar.gz', digest: `sha256:${crypto.createHash('sha256').update(bytes).digest('hex')}` }],
  };
  let downloads = 0;
  const web = http.createServer((ask, answer) => {
    if (ask.url === '/latest') return answer.end(JSON.stringify(release));
    downloads++;
    answer.end(bytes);
  });
  await new Promise((done) => web.listen(0, '127.0.0.1', done));
  t.after(() => web.close());
  const latest = `http://127.0.0.1:${web.address().port}/latest`;
  release.assets[0].browser_download_url = latest.replace('latest', 'file');
  const run = () => server.download(storage, { asset: 'cli.tar.gz', latest });

  const file = await run();
  assert.equal(fs.readFileSync(file, 'utf8'), 'one');
  assert.ok(fs.existsSync(path.join(path.dirname(file), 'anthorum-engine')));
  await run();
  assert.equal(downloads, 1, 'the same version is not downloaded twice');

  release.tag_name = 'v1.0.1+2';
  const right = release.assets[0].digest;
  release.assets[0].digest = 'sha256:00';
  await assert.rejects(run, /did not arrive whole/);
  assert.equal(server.downloaded(storage).file, file);

  release.assets[0].digest = right;
  const newer = await run();
  assert.notEqual(newer, file);
  server.tidy(storage);
  assert.deepEqual(fs.readdirSync(storage).sort(), ['current', 'v1.0.1+2']);
});

test('colours', async () => {
  const wasm = fs.readFileSync(require.resolve('vscode-oniguruma/release/onig.wasm'));
  await oniguruma.loadWASM(wasm);
  const file = path.join(__dirname, '../syntaxes/typst.tmLanguage.json');
  const registry = new Registry({
    onigLib: Promise.resolve({
      createOnigScanner: (p) => new oniguruma.OnigScanner(p),
      createOnigString: (s) => new oniguruma.OnigString(s),
    }),
    loadGrammar: async () => JSON.parse(fs.readFileSync(file, 'utf8')),
  });
  const grammar = await registry.loadGrammar('source.typst');
  let stack = INITIAL;
  const got = {};
  const text = `= Head <intro>
Text *bold* and _it_ in snake_case_name, 2*3*4 at https://example.org/a_b.
#let f(x, y: 2pt) = { x + 1 } // note
Then #f(1)[inner *deep*] after. See @intro.
#anthorum.ref-note("some-id")[Title] tail
$ sum_(i=0)^n x^2 "words" $ plain
/* a /* b */ c */ free
\`#raw\` out
#if true [yes] else [no]
last word`;
  for (const line of text.split('\n')) {
    const result = grammar.tokenizeLine(line, stack);
    stack = result.ruleStack;
    for (const token of result.tokens) {
      const word = line.slice(token.startIndex, token.endIndex).trim();
      if (word) got[word] ??= token.scopes.slice(1).join(' ');
    }
  }
  const is = (word, scope) => assert.match(got[word] ?? `no token "${word}"`, new RegExp(scope), word);
  const plain = (word) => assert.equal(got[word], '', word);
  is('Head', 'markup.heading');
  is('<intro>', 'label');
  is('bold', 'markup.bold');
  is('it', 'markup.italic');
  is('https://example.org/a_b', 'link');
  is('let', 'keyword');
  is('y', 'parameter');
  is('2pt', 'numeric');
  is('// note', 'comment');
  is('deep', 'markup.bold');
  is('@intro', 'reference');
  is('ref-note', 'function');
  is('some-id', 'string');
  is('sum', 'math');
  is('words', 'string');
  is('#raw', 'raw');
  is('else', 'keyword');
  for (const word of ['Then', 'after. See', 'tail', 'plain', 'free', 'out', 'last word', 'in snake_case_name, 2*3*4 at']) plain(word);
});
