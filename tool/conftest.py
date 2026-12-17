import pytest


@pytest.fixture(autouse=True)
def _skip_running_app_check(monkeypatch):
    # Tests never touch the real vault; the guard stays on for real runs.
    monkeypatch.setenv("VAULT_DEDUPE_SKIP_APP_CHECK", "1")


@pytest.fixture(autouse=True)
def _app_folder_under_home(monkeypatch):
    # tool/app_paths.py follows Path.home(), which tests point at tmp_path.
    for name in ("ANTHORUM_APP_DIR", "ANTHORUM_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CONFIG_HOME"):
        monkeypatch.delenv(name, raising=False)
