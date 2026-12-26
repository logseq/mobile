#!/usr/bin/env python3
"""Resolve the active Android graph using the persisted checkpoint identity."""
import argparse
import json
import os
import sqlite3
import subprocess
import tempfile
from pathlib import PurePosixPath


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--app", default="com.logseq.logseq")
    parser.add_argument("--graph-id", required=True)
    options = parser.parse_args()

    def read_bytes(*args):
        return subprocess.check_output(
            ["adb", "-s", options.device, "exec-out", "run-as", options.app, *args]
        )

    def read(*args):
        return read_bytes(*args).decode()

    matches = []
    for entry in read("find", "files/graphs", "-name", "graph.sqlite").splitlines():
        path = PurePosixPath(entry)
        if len(path.parts) != 4 or path.parts[:2] != ("files", "graphs"):
            continue
        temporary = None
        try:
            data = read_bytes("cat", str(path))
            with tempfile.NamedTemporaryFile(delete=False) as saved:
                saved.write(data)
                temporary = saved.name
            db = sqlite3.connect(f"file:{temporary}?mode=ro", uri=True)
            try:
                row = db.execute(
                    "SELECT graph_id FROM sync_meta WHERE singleton = 1 LIMIT 1"
                ).fetchone()
            finally:
                db.close()
            if row and row[0] == options.graph_id:
                matches.append(str(path.parent))
        except (OSError, sqlite3.Error, subprocess.CalledProcessError):
            continue
        finally:
            if temporary:
                try:
                    os.unlink(temporary)
                except OSError:
                    pass
    # Keep legacy files readable until the graph has been opened by this build.
    for entry in read("find", "files/graphs", "-name", "sync.checkpoint").splitlines():
        path = PurePosixPath(entry)
        if len(path.parts) != 4 or path.parts[:2] != ("files", "graphs"):
            continue
        try:
            checkpoint = json.loads(read("cat", str(path)))
            if isinstance(checkpoint, list) and checkpoint[:1] == ["^ "]:
                checkpoint = dict(zip(checkpoint[1::2], checkpoint[2::2]))
            if isinstance(checkpoint, dict) and checkpoint.get("~:graph-id") == options.graph_id:
                matches.append(str(path.parent))
        except (ValueError, subprocess.CalledProcessError):
            continue
    matches = sorted(set(matches))
    if not matches:
        raise SystemExit("No checkpoint matches the selected graph.")
    # Match the app's policy: stable named folders precede a legacy ID folder.
    print(sorted(matches, key=lambda path: (PurePosixPath(path).name == options.graph_id, path))[0])


if __name__ == "__main__":
    main()
