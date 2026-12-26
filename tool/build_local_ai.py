"""Makes the zip testers get: Local AI for Anthorum (docs/modules/workers/local-ai.md).

    python3 tool/build_local_ai.py [folder]     writes Anthorum-Local-AI.zip there (default: build)

The files are named here one by one, so nothing else of a working copy can get into the package.
"""
import sys
import zipfile
from pathlib import Path

TOOL = Path(__file__).resolve().parent
TOP = "Anthorum Local AI"
STARTERS = ("README.txt", "Start on Mac.command", "Remove on Mac.command", "Start on Windows.cmd", "Remove on Windows.cmd")
LIBRARY = ("app_paths", "vault_files", "typst_text", "transcribe_worker", "transcribe_files", "transcribe_model",
           "transcribe_speech", "transcribe_translation", "transcribe_screenshots", "transcribe_stages",
           "transcribe_heartbeat", "audio_v2")


def files():
    """{path in the zip: bytes}"""
    found = {name: (TOOL / "local_ai" / name).read_bytes() for name in STARTERS}
    for name in ("README.txt", "Start on Windows.cmd", "Remove on Windows.cmd"):  # Windows' own line ends
        found[name] = found[name].replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
    found["app/local_ai.py"] = (TOOL / "local_ai/local_ai.py").read_bytes()
    found["app/LICENSE.txt"] = (TOOL.parent / "LICENSE").read_bytes()
    for name in LIBRARY:
        found[f"app/lib/{name}.py"] = (TOOL / f"{name}.py").read_bytes()
    return found


def build(folder):
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / "Anthorum-Local-AI.zip"
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as package:
        for name, data in files().items():
            entry = zipfile.ZipInfo(f"{TOP}/{name}", (2026, 1, 1, 0, 0, 0))
            entry.create_system = 3  # keeps the Mac starters executable, also when built on Windows
            entry.external_attr = (0o100755 if name.endswith(".command") else 0o100644) << 16
            entry.compress_type = zipfile.ZIP_DEFLATED
            package.writestr(entry, data)
    return target


if __name__ == "__main__":
    print(build(sys.argv[1] if len(sys.argv) > 1 else TOOL.parent / "build"))
