import ast
import plistlib
import re
from pathlib import Path

TOOL = Path(__file__).parent


def test_every_local_import_is_installed():
    # enrich crashed on the Mac with "No module named enrich_store": the script copied the worker, not what it imports.
    modules = set(re.search(r'^MODULES="([^"]+)"', (TOOL / "install_worker.sh").read_text(), re.M).group(1).split())
    for module in modules:
        for node in ast.walk(ast.parse((TOOL / f"{module}.py").read_text(encoding="utf-8"))):
            names = [a.name for a in node.names] if isinstance(node, ast.Import) else [node.module] if isinstance(node, ast.ImportFrom) and node.module and not node.level else []
            for name in names:
                top = name.split(".")[0]
                if (TOOL / f"{top}.py").exists():
                    assert top in modules, f"{module} imports {top}, which install_worker.sh does not install"


def test_every_job_has_a_template_that_can_be_read():
    for job in re.search(r"^for job in ([^;]+);", (TOOL / "install_worker.sh").read_text(), re.M).group(1).split():
        plist = plistlib.loads((TOOL / f"launchd/org.anthorum.{job}.plist.template").read_bytes())
        assert plist["Label"] == f"org.anthorum.{job}"
        assert f"@REPO@/tool/{job}_worker.py" in plist["ProgramArguments"]
