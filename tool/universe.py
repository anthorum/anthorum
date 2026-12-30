# Feature: ci
"""Keep the packages on Typst Universe equal to the ones in this repository.

    python3 tool/universe.py check       # does Universe have what we have?
    python3 tool/universe.py copy DIR    # write packages/preview/... into DIR

Universe takes a package through a pull request to typst/packages. Until that
is merged, `check` compares with its branch `NAME-VERSION` in our fork; after
it, with the published files. A published version never changes, so a package
that differs from it needs a new version. A release and the nightly run do
`check`: it fails when ours differ, not while a request waits for its review
and not when GitHub cannot be reached.
"""
import hashlib
import re
import shutil
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ("typst/anthorum", "typst/packages/anthorum-diagram/0.1.0")
RAW = "https://raw.githubusercontent.com"
PUBLISHED = f"{RAW}/typst/packages/main"
FORK = f"{RAW}/berlogabob/packages"


def package(folder):
    """Name, version and the files to submit: all but the tests."""
    toml = (folder / "typst.toml").read_text()
    name, version = (re.search(rf'^{key} = "([^"]+)"', toml, re.M).group(1) for key in ("name", "version"))
    files = {}
    for path in sorted(folder.rglob("*")):
        relative = path.relative_to(folder).as_posix()
        if path.is_file() and not relative.startswith("tests/") and path.name != ".DS_Store":
            files[relative] = path.read_bytes()
    # Tests are not submitted, so the manifest does not exclude them there.
    files["typst.toml"] = files["typst.toml"].replace(b'"/tests/", ', b"").replace(b'exclude = ["/tests/"]\n', b"")
    return name, version, files


def fetch(url):
    """The file at [url], or None when there is none."""
    try:
        with urllib.request.urlopen(url, timeout=30) as answer:
            return answer.read()
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise


def differences(files, base, get=fetch):
    """Our files that [base] lacks or has with other content."""
    digest = lambda data: data and hashlib.sha256(data).digest()
    return [path for path, data in files.items() if digest(get(f"{base}/{path}")) != digest(data)]


def check(folder, get=fetch):
    """What is wrong with one package on Universe, or None, and its state."""
    name, version, files = package(folder)
    path = f"packages/preview/{name}/{version}"
    published = f"{PUBLISHED}/{path}"
    if get(f"{published}/typst.toml") is not None:
        changed = differences(files, published, get)
        if changed:
            return f"{name} {version} is published and ours has changed: give it a new version and submit that ({', '.join(changed)})", "published"
        return None, "published"
    branch = f"{FORK}/{name}-{version}/{path}"
    if get(f"{branch}/typst.toml") is None:
        return f"{name} {version} is not submitted: no branch {name}-{version} in the fork", "missing"
    changed = differences(files, branch, get)
    if changed:
        return f"{name} {version}: the open request is behind ({', '.join(changed)})", "waiting"
    return None, "waiting"


def main(arguments):
    folders = [ROOT / source for source in SOURCES]
    if arguments == ["check"]:
        problems = 0
        for folder in folders:
            try:
                problem, state = check(folder)
            except OSError as error:  # no network, a time-out, an answer other than 404
                print(f"::warning::{folder.relative_to(ROOT)}: not compared, GitHub did not answer ({error})")
                continue
            print(problem or f"{folder.relative_to(ROOT)}: up to date, {'published' if state == 'published' else 'waiting for the review'}")
            problems += problem is not None
        return 1 if problems else 0
    if len(arguments) == 2 and arguments[0] == "copy":
        for folder in folders:
            name, version, files = package(folder)
            target = Path(arguments[1]) / "packages/preview" / name / version
            if target.exists():
                shutil.rmtree(target)
            for path, data in files.items():
                (target / path).parent.mkdir(parents=True, exist_ok=True)
                (target / path).write_bytes(data)
            print(target)
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
