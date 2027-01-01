// Finds the `anthorum` command, or downloads it from the last release on GitHub.
// No `vscode` in here, so it is tested without an editor.
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');

// Not api.github.com: it answers 60 questions an hour for a whole office or VPN.
const LATEST = 'https://github.com/anthorum/anthorum/releases/latest/download';
const exe = process.platform === 'win32' ? 'anthorum.exe' : 'anthorum';

/** The file of a release for this computer; undefined when there is none. */
function assetName(platform = process.platform, arch = process.arch) {
  return {
    'darwin arm64': 'anthorum-cli-macos-arm64.tar.gz',
    'linux x64': 'anthorum-cli-linux-x64.tar.gz',
    'win32 x64': 'anthorum-cli-windows-x64.zip',
    // Windows on ARM runs x64 programs.
    'win32 arm64': 'anthorum-cli-windows-x64.zip',
  }[`${platform} ${arch}`];
}

function isFile(file) {
  try {
    return fs.statSync(file).isFile();
  } catch {
    return false;
  }
}

/** The downloaded command: `<storage>/<id>/anthorum`, named by `<storage>/current`; the id is from its sum. */
function downloaded(storage) {
  try {
    const id = fs.readFileSync(path.join(storage, 'current'), 'utf8').trim();
    const file = path.join(storage, id, exe);
    return isFile(file) ? { file, id } : undefined;
  } catch {
    return undefined;
  }
}

/** Setting, `PATH`, the Anthorum app's command, download: the first that is there. */
function find({ setting, storage, env = process.env, home = os.homedir() }) {
  if (setting) return setting.replace(/^~(?=[\\/])/, home);
  const folders = (env.PATH ?? env.Path ?? '').split(path.delimiter).filter(path.isAbsolute);
  // An editor started from the Dock or a menu may not have the shell's PATH.
  folders.push(path.join(home, '.local', 'bin'));
  return folders.map((f) => path.join(f, exe)).find(isFile) ?? downloaded(storage)?.file;
}

async function get(url, options) {
  const answer = await fetch(url, { headers: { 'User-Agent': 'anthorum-vscode' }, ...options });
  if (!answer.ok) throw new Error(`${new URL(url).host} answered ${answer.status}`);
  return answer;
}

/** Downloads the last release unless it is here already. Returns its command. */
async function download(storage, { asset = assetName(), latest = LATEST } = {}) {
  if (!asset) throw new Error(`There is no download for ${process.platform} ${process.arch}`);
  const text = await (await get(`${latest}/${asset}.sha256`, { signal: AbortSignal.timeout(30_000) })).text();
  const sum = /^[0-9a-f]{64}\b/.exec(text)?.[0];
  if (!sum) throw new Error(`The last release has no sum for ${asset}`);
  const id = sum.slice(0, 16);
  const here = downloaded(storage);
  if (here?.id === id) return here.file;

  fs.mkdirSync(storage, { recursive: true });
  const work = fs.mkdtempSync(path.join(storage, 'new-'));
  try {
    const bytes = Buffer.from(await (await get(`${latest}/${asset}`)).arrayBuffer());
    if (crypto.createHash('sha256').update(bytes).digest('hex') !== sum) throw new Error(`${asset} did not arrive whole`);
    const archive = path.join(work, asset);
    fs.writeFileSync(archive, bytes);
    const out = path.join(work, 'out');
    fs.mkdirSync(out);
    // Windows has its own tar, which reads zip; the one of Git, often first on PATH, does not.
    const tar = process.platform === 'win32' ? path.join(process.env.SystemRoot, 'System32', 'tar.exe') : 'tar';
    await promisify(execFile)(tar, ['-xf', archive, '-C', out]);
    if (!isFile(path.join(out, exe))) throw new Error(`${asset} has no ${exe}`);
    const place = path.join(storage, id);
    fs.rmSync(place, { recursive: true, force: true });
    fs.renameSync(out, place);
    fs.writeFileSync(path.join(storage, 'current'), id);
    return path.join(place, exe);
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
}

/** Whether another window may still be downloading into it. */
function busy(folder) {
  return path.basename(folder).startsWith('new-') && Date.now() - fs.statSync(folder).mtimeMs < 60 * 60 * 1000;
}

/** Removes downloaded versions other than the current one. One in use stays for the next time. */
function tidy(storage) {
  const id = downloaded(storage)?.id;
  if (!id) return;
  for (const name of fs.readdirSync(storage)) {
    if (name === id || name === 'current') continue;
    try {
      if (busy(path.join(storage, name))) continue;
      fs.rmSync(path.join(storage, name), { recursive: true, force: true });
    } catch {
      // Windows keeps a running program.
    }
  }
}

module.exports = { assetName, download, downloaded, find, tidy };
