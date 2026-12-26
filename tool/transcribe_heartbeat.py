"""The file that tells the app which worker is alive and which models it reaches."""

from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re

import transcribe_model as client
import vault_files


def write_heartbeat(vault, settings, state, state_path, now, hostname, probe):
    """Best effort presence and cached connection health; never break jobs."""
    try:
        host = hostname()
        filename = re.sub(r"[^A-Za-z0-9_.-]", "_", host).strip(".") or "unknown"
        now = now.astimezone(timezone.utc)
        connections = {}
        cache = state.setdefault("connection_probes", {}) if settings.get("connections") else {}
        for connection in settings.get("connections", []):
            identifier = connection["id"]
            previous = cache.get(identifier, {})
            age = now.timestamp() - previous.get("last_probe", 0)
            if previous.get("url") != connection["url"] or not 0 <= age < 300:
                try:
                    result = ({"reachable": True, "loaded": []} if connection.get("kind") in client.CLI
                              else probe(*client.connection_credentials(connection)))
                except Exception:
                    result = {"reachable": False, "loaded": []}
                previous = {"url": connection["url"], "last_probe": now.timestamp(),
                            "result": result}
                cache[identifier] = previous
            connections[identifier] = previous["result"]
        prefix = "models--Systran--faster-whisper-"
        hub = Path.home() / ".cache/huggingface/hub"
        models = sorted(path.name[len(prefix):] for path in hub.glob(prefix + "*")
                        if path.is_dir())
        heartbeat = {"host": host, "last_seen": now.isoformat(),
                     "whisper_models": models, "connections": connections}
        vault_files.write_json(state_path, state)
        directory = vault / "_system/workers"
        directory.mkdir(parents=True, exist_ok=True)
        target = directory / (filename + ".json")
        for other in directory.glob("*.json"):  # stale hosts must not win the app's merge
            try:
                if other != target and now - datetime.fromisoformat(json.loads(
                        other.read_text(encoding="utf-8"))["last_seen"]) > timedelta(days=7):
                    other.unlink()
            except Exception:
                pass
        # Rewrite only on change or every 4 min (apps treat >5 min as offline): each write changes the synced
        # folder, and phones then run a full sync on every poll.
        try:
            previous = json.loads(target.read_text(encoding="utf-8"))
            seen = datetime.fromisoformat(previous.pop("last_seen"))
            fresh = {k: v for k, v in heartbeat.items() if k != "last_seen"}
            if previous == fresh and (now - seen).total_seconds() < 240:
                return
        except Exception:
            pass
        vault_files.write_json(target, heartbeat)
    except Exception as error:
        print(f"heartbeat not written: {error}", flush=True)
