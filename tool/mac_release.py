#!/usr/bin/env python3
# Feature: ci
"""The Mac part of a release on our own Mac, so that it does not wait for one of GitHub's.

    python3 tool/mac_release.py build COMMIT      # on the Mac, before the tag; about an hour
    python3 tool/mac_release.py ready SHA FOLDER  # in release.yml: what is there already?

`build` takes a commit of a branch of our own repository, never of a fork, and
works in a copy of its own with a home folder of its own, so the real app, its
settings and its notes stay as they are. When the build and the Mac tests all pass
it puts the files in a draft release `mac-<commit>`, which only people who may
write to the repository can see or make. Anything else leaves no draft.

`ready` fetches that draft and prints files=, goldens= and integration= (true or
false). Whatever is false runs on GitHub's Macs. The two tests also count when they
passed in an earlier run of ours on the same commit.

This Mac is not a GitHub runner on purpose: the repository is public, and a runner
would let a stranger's pull request ask for it.
"""
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
from pathlib import Path

REPO = "anthorum/anthorum"
FILES = (
    "Anthorum-macos.zip",
    "Anthorum-macos.zip.sha256",
    "Anthorum-macos-symbols.zip",
    "anthorum-cli-macos-arm64.tar.gz",
    "anthorum-cli-macos-arm64.tar.gz.sha256",
)
SUMS = "SHA256SUMS"
# Free disk space: to start, and never less while it runs. The owner's own app
# and notes are on this disk.
START_GB = 20
STOP_GB = 8
# Step names in ci.yml, pictures.yml and integration.yml.
STEPS = {"goldens": "Golden tests", "integration": "Integration tests"}
OWN_EVENTS = ("push", "workflow_dispatch", "schedule")
LSREGISTER = ("/System/Library/Frameworks/CoreServices.framework/Frameworks/"
              "LaunchServices.framework/Support/lsregister")


def out(*command, **more):
    return subprocess.run(command, check=True, stdout=subprocess.PIPE, text=True, **more).stdout


def digest(path):
    total = hashlib.sha256()
    with open(path, "rb") as file:
        while block := file.read(1 << 20):
            total.update(block)
    return total.hexdigest()


def write_sums(folder):
    (folder / SUMS).write_text("".join(f"{digest(folder / name)}  {name}\n" for name in FILES))


def whole(folder):
    """Every file is there and is the one the Mac wrote."""
    try:
        sums = dict(reversed(line.split("  ", 1)) for line in (folder / SUMS).read_text().splitlines())
        return set(sums) == set(FILES) and all(digest(folder / n) == s for n, s in sums.items())
    except (OSError, ValueError):
        return False


def passed(runs, jobs_of):
    """The tests that passed in one of `runs`; a pull request's run tests another tree."""
    done = set()
    for run in runs:
        if run["event"] not in OWN_EVENTS:
            continue
        for job in jobs_of(run["id"]):
            good = {step["name"] for step in job.get("steps") or [] if step["conclusion"] == "success"}
            if job["conclusion"] == "success":
                done |= {test for test, step in STEPS.items() if step in good}
    return done


def ready(sha, folder):
    folder = Path(folder)
    found = {"files": False, "goldens": False, "integration": False}
    try:
        drafts = json.loads(out("gh", "api", f"repos/{REPO}/releases?per_page=100"))
        if any(r["draft"] and r["tag_name"] == f"mac-{sha}" for r in drafts):
            out("gh", "release", "download", f"mac-{sha}", "--repo", REPO, "--dir", str(folder))
            found = dict.fromkeys(found, whole(folder))
            (folder / SUMS).unlink(missing_ok=True)
        if not found["files"]:
            runs = json.loads(out("gh", "api", f"repos/{REPO}/actions/runs?head_sha={sha}&per_page=100"))
            jobs = lambda run: json.loads(  # noqa: E731
                out("gh", "api", f"repos/{REPO}/actions/runs/{run}/jobs?per_page=100"))["jobs"]
            found.update(dict.fromkeys(passed(runs["workflow_runs"], jobs), True))
    except (subprocess.CalledProcessError, ValueError, KeyError) as error:
        # Nothing is lost: GitHub's Macs do what is not found.
        print(f"::warning::Could not look for finished Mac work: {error}", file=sys.stderr)
    for name, value in found.items():
        print(f"{name}={str(value).lower()}")


def free_gb():
    return shutil.disk_usage(Path.home()).free / 1e9


def watched(command, every=10, **more):
    """Runs it, and stops it with all it started when the disk gets too full or this script is stopped."""
    process = subprocess.Popen(command, start_new_session=True, **more)
    try:
        while True:
            try:
                status = process.wait(every)
                break
            except subprocess.TimeoutExpired:
                if free_gb() < STOP_GB:
                    sys.exit(f"Stopped: less than {STOP_GB} GB free. GitHub does the Mac part.")
        if status:
            raise subprocess.CalledProcessError(status, command)
    finally:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass  # all of it has ended
        process.wait()


def own_environment(home):
    """The build's own home, with the downloads of the real one."""
    real = Path.home()
    keep = {"PUB_CACHE": ".pub-cache", "CARGO_HOME": ".cargo", "RUSTUP_HOME": ".rustup", "CP_HOME_DIR": ".cocoapods"}
    env = {name: value for name, value in os.environ.items()
           if not any(word in name for word in ("TOKEN", "SECRET", "PASSWORD", "API_KEY"))}
    for name, folder in keep.items():
        env.setdefault(name, str(real / folder))
    env.update(HOME=str(home), ANTHORUM_HOME=str(home / "Anthorum"),
               ANTHORUM_VAULT_DIR=str(home / "Vault"), ANTHORUM_INSTANCE="release-check")
    return env


def forget_app(copy):
    """macOS lists every app it sees: keep the copies out of its "open with"."""
    for app in copy.glob("build/macos/Build/Products/*/*.app"):
        subprocess.run([LSREGISTER, "-u", str(app)], check=False)


def build(commit):
    if sys.platform != "darwin":
        sys.exit("This part runs on the Mac.")
    root = Path(__file__).resolve().parents[1]
    url = f"https://github.com/{REPO}.git"
    # Branches only: refs/pull/* would hold code of strangers.
    subprocess.run(["git", "fetch", "-q", "--prune", url, "+refs/heads/*:refs/mac-release/*"], cwd=root, check=True)
    # The last version, for release_check.py. No --prune here: it would remove tags that only this Mac has.
    subprocess.run(["git", "fetch", "-q", url, "refs/tags/v*:refs/tags/v*"], cwd=root, check=False)
    sha = out("git", "rev-parse", "--verify", f"{commit}^{{commit}}", cwd=root).strip()
    if not out("git", "for-each-ref", f"--contains={sha}", "refs/mac-release", cwd=root).strip():
        sys.exit(f"{sha} is on no branch of {REPO}.")
    place = Path.home() / ".cache/anthorum-release" / sha[:12]
    if place.exists():
        sys.exit(f"{place} is in use or left over: look at it, then remove it.")
    if free_gb() < START_GB:
        sys.exit(f"{free_gb():.0f} GB free, {START_GB} needed. GitHub does the Mac part.")

    # `kill` cleans up too, as Ctrl-C does.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit("Stopped."))
    copy, home, files = place / "copy", place / "home", place / "files"
    home.mkdir(parents=True)
    env = own_environment(home)

    def run(*command, **extra):
        print("+", *command, flush=True)
        watched(["caffeinate", "-i", *command], cwd=copy, env={**env, **extra})

    try:
        out("git", "worktree", "add", "-q", "--detach", str(copy), sha, cwd=root)
        # What fell behind is found here, before the tag, not after it.
        run(sys.executable, "tool/release_check.py", "--release")
        run("./tool/mac_build.sh", str(files))
        write_sums(files)
        forget_app(copy)
        # Room for the tests, which build the app again but not the native library.
        shutil.rmtree(copy / "build")
        shutil.rmtree(copy / "packages/anthorum_engine/target")
        for made in (copy / "packages/typst_flutter").glob(".native-build-*"):
            shutil.rmtree(made)
        run("flutter", "test", "test/golden", GOLDENS="1")
        # The tests start the app: never as the real one.
        name = copy / "macos/Runner/Configs/AppInfo.xcconfig"
        text = name.read_text()
        changed = text.replace("= org.anthorum.app\n", "= org.anthorum.app.profiletest\n")
        if changed == text:
            sys.exit(f"No app id to change in {name.name}.")
        name.write_text(changed)
        run("./tool/mac_integration.sh")
        tag = f"mac-{sha}"
        subprocess.run(["gh", "release", "delete", tag, "--repo", REPO, "--yes"],
                       check=False, stderr=subprocess.DEVNULL)
        # The list of sums makes it whole, so an upload that stops half way does not count.
        subprocess.run(["gh", "release", "create", tag, "--repo", REPO, "--draft", "--target", sha,
                        "--title", "Mac files for a release (do not publish)",
                        "--notes", "Built and tested by tool/mac_release.py; release.yml takes them and deletes this draft.",
                        *(str(files / n) for n in FILES), str(files / SUMS)], check=True)
        print(f"Ready: a release of {sha} takes these files.")
    finally:
        forget_app(copy)
        subprocess.run(["git", "worktree", "remove", "--force", str(copy)], cwd=root, check=False)
        shutil.rmtree(place, ignore_errors=True)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "build":
        build(sys.argv[2])
    elif len(sys.argv) == 4 and sys.argv[1] == "ready":
        ready(*sys.argv[2:])
    else:
        sys.exit(__doc__)
