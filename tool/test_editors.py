"""The extensions for VS Code and Zed offer what the server has, and download files that a release has."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVER = "packages/anthorum_core/lib/src/language_server.dart"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def test_vs_code_has_every_command_of_the_server():
    block = re.search(r"'commands': \[(.*?)\]", read(SERVER), re.S)[1]
    package = json.loads(read("editors/vscode/package.json"))
    offered = {c["command"] for c in package["contributes"]["commands"]}
    assert offered == set(re.findall(r"'(anthorum\.\w+)'", block)) | {"anthorum.restart"}
    guide = read("docs/editors.md")
    assert [c for c in offered - {"anthorum.restart"} if f"`{c}`" not in guide] == []


def test_the_downloads_are_files_of_a_release():
    release = read(".github/workflows/release.yml")
    for source in ("editors/vscode/server.js", "editors/zed/src/lib.rs"):
        names = set(re.findall(r"anthorum-cli-[\w.-]+", read(source)))
        assert len(names) == 3, source
        assert [n for n in names if f"dist/{n}\n" not in release or f"dist/{n}.sha256\n" not in release] == [], source
        assert "api.github.com" not in read(source).replace("// Not api.github.com", ""), "its limit is for a whole office"


def test_zed_says_one_version():
    versions = {re.search(r'^version = "(.*)"', read(f"editors/zed/{f}"), re.M)[1] for f in ("extension.toml", "Cargo.toml")}
    assert len(versions) == 1


def test_the_marketplace_finds_the_workflow_it_trusts():
    """Trusted Publishing is bound to the file's name; the Marketplace refuses any other."""
    job = read(".github/workflows/stores.yml")
    assert "--oidc" in job and "id-token: write" in job and "refs/heads/main" in job
