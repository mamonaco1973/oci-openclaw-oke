#!/usr/bin/env python3
"""Keep OpenClaw's state between sessions.

OpenClaw stores chats and settings in SQLite databases in WAL mode, which
needs shared memory and so cannot run on a network file system. The live state
stays on the pod's own disk; this script saves a copy to the user's home on
the file share and brings it back when the next session starts.

Usage, as the user:
  session-state.py save <state-dir> <archive>
  session-state.py restore <state-dir> <archive>
"""

import os
import pathlib
import shutil
import sqlite3
import sys
import tarfile
import tempfile
import time

# Rebuilt on start, or only meaningful to the process that wrote them.
SKIP_DIRS = {"tmp", "logs", "cache", "browser", "node_modules"}
SKIP_ENDS = ("-wal", "-shm", "-journal", ".lock", ".sock", ".pid")


def is_sqlite(path):
    """True if the file starts with SQLite's signature."""
    with open(path, "rb") as fh:
        return fh.read(16) == b"SQLite format 3\0"


def save(state, archive):
    """Copy the state consistently, then swap the archive into place."""
    with tempfile.TemporaryDirectory() as work:
        copy = pathlib.Path(work) / "state"
        for folder, dirs, files in os.walk(state):
            dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
            target = copy / os.path.relpath(folder, state)
            target.mkdir(parents=True, exist_ok=True)
            for name in files:
                src = pathlib.Path(folder) / name
                if name.endswith(SKIP_ENDS) or not src.is_file():
                    continue
                try:
                    if is_sqlite(src):
                        # The backup API takes a clean copy of a live database.
                        with sqlite3.connect(src, timeout=10) as live, \
                                sqlite3.connect(target / name) as dst:
                            live.backup(dst)
                        live.close()
                        dst.close()
                        os.chmod(target / name, 0o600)
                    else:
                        shutil.copy2(src, target / name)
                except FileNotFoundError:
                    continue            # removed while we were walking
        archive.parent.mkdir(parents=True, exist_ok=True)
        part = archive.with_suffix(".part")
        fd = os.open(part, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as fh:
            with tarfile.open(fileobj=fh, mode="w:gz", compresslevel=3) as tar:
                tar.add(copy, arcname=".")
            fh.flush()
            os.fsync(fh.fileno())
        # A pod killed mid-save leaves the previous archive untouched.
        os.replace(part, archive)


def private(member, path):
    """tarfile's safe filter, minus any access for group and others.

    OpenClaw refuses to start if its credential folder is open to others.
    """
    member = tarfile.data_filter(member, path)
    mode = 0o700 if member.isdir() else (member.mode or 0o600) & 0o700
    return member.replace(mode=mode, deep=False)


def restore(state, archive):
    """Unpack the last archive; a damaged one is set aside, not fatal."""
    if not archive.exists():
        print("session-state: no earlier session to restore")
        return
    try:
        with tarfile.open(archive) as tar:
            tar.extractall(state, filter=private)
        print("session-state: restored the last session")
    except (tarfile.TarError, OSError, EOFError) as err:
        aside = archive.with_name(f"{archive.name}.bad-{int(time.time())}")
        archive.rename(aside)
        shutil.rmtree(state, ignore_errors=True)
        state.mkdir(mode=0o700, parents=True, exist_ok=True)
        print(f"session-state: archive unreadable ({err}); kept as {aside}")


if __name__ == "__main__":
    action, state_dir, archive_path = sys.argv[1:4]
    {"save": save, "restore": restore}[action](
        pathlib.Path(state_dir), pathlib.Path(archive_path))
