// Finds the `anthorum` command, or downloads it from the last release on GitHub.
// No `vscode` in here, so it is tested without an editor.
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');

const LATEST = 'https://api.github.com/repos/anthorum/anthorum/releases/latest';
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

/** The downloaded command: `<storage>/<tag>/anthorum`, named by `<storage>/current`. */
function downloaded(storage) {
  try {
    const tag = fs.readFileSync(path.join(storage, 'current'), 'utf8').trim();
    const file = path.join(storage, tag, exe);
    return isFile(file) ? { file, tag } : undefined;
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
  const release = await (await get(latest, { signal: AbortSignal.timeout(30_000) })).json();
  const tag = release.tag_name;
  const here = downloaded(storage);
  if (here?.tag === tag) return here.file;
  const found = release.assets.find((a) => a.name === asset);
  if (!found || !/^[\w.+-]+$/.test(tag)) throw new Error(`Release ${tag} has no ${asset}`);

  fs.mkdirSync(storage, { recursive: true });
  const work = fs.mkdtempSync(path.join(storage, 'new-'));
  try {
    const bytes = Buffer.from(await (await get(found.browser_download_url)).arrayBuffer());
    const sum = `sha256:${crypto.createHash('sha256').update(bytes).digest('hex')}`;
    if (sum !== found.digest) throw new Error(`${asset} did not arrive whole`);
    const archive = path.join(work, asset);
    fs.writeFileSync(archive, bytes);
    const out = path.join(work, 'out');
    fs.mkdirSync(out);
    // Windows has its own tar, which reads zip; the one of Git, often first on PATH, does not.
    const tar = process.platform === 'win32' ? path.join(process.env.SystemRoot, 'System32', 'tar.exe') : 'tar';
    await promisify(execFile)(tar, ['-xf', archive, '-C', out]);
    if (!isFile(path.join(out, exe))) throw new Error(`${asset} has no ${exe}`);
    const place = path.join(storage, tag);
    fs.rmSync(place, { recursive: true, force: true });
    fs.renameSync(out, place);
    fs.writeFileSync(path.join(storage, 'current'), tag);
    return path.join(place, exe);
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
}

/** Removes downloaded versions other than the current one. One in use stays for the next time. */
function tidy(storage) {
  const tag = downloaded(storage)?.tag;
  if (!tag) return;
  for (const name of fs.readdirSync(storage)) {
    if (name === tag || name === 'current') continue;
    try {
      fs.rmSync(path.join(storage, name), { recursive: true, force: true });
    } catch {
      // Windows keeps a running program.
    }
  }
}

module.exports = { assetName, download, downloaded, find, tidy };
