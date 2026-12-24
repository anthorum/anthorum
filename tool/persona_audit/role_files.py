"""The team's role files: the shared ones of packages/button_walk/roles and the app's own."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FOLDERS = (ROOT / "packages/button_walk/roles", ROOT / "test/personas/team")


def files() -> list[Path]:
    """All role files, by name."""
    return sorted((f for d in FOLDERS for f in d.glob("*.yaml")), key=lambda f: f.name)


def path(role_id: str) -> Path:
    """The file of a role; the app's own goes before a shared one."""
    for folder in reversed(FOLDERS):
        if (folder / f"{role_id}.yaml").is_file():
            return folder / f"{role_id}.yaml"
    raise FileNotFoundError(f"no role {role_id}")
