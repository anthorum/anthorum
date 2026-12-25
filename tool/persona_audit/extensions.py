"""The app's extension ids, read from the app's own list, so that no tester runs with an old copy of it."""
import re
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[2] / "packages/anthorum_core/lib/src/extension_settings.dart"


def app_extensions(source=SOURCE):
    found = re.search(r"const optionalBuiltInExtensions = \{(.*?)\n\};", Path(source).read_text(encoding="utf-8"), re.S)
    ids = re.findall(r"^  '([a-z0-9-]+)':", found[1], re.M) if found else []
    if not ids:
        raise SystemExit(f"no list of extensions in {source}: update tool/persona_audit/extensions.py")
    return ids
