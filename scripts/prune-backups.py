"""Expire only complete 4082 deployment backups, under the instance deployment lock."""
import argparse
from datetime import datetime
import json
from pathlib import Path
import re
import shutil
import subprocess


def candidates(base):
    pattern = re.compile(re.escape(base.name) + r"\.bak-(\d{8}-\d{6})-\d+")
    for path in base.parent.iterdir():
        match = pattern.fullmatch(path.name)
        if not match or path.is_symlink() or not path.is_dir() or path.is_mount():
            continue
        try:
            datetime.strptime(match[1], "%Y%m%d-%H%M%S")
        except ValueError:
            continue
        if (path / "ygopro-server.js").is_file() and (path / "config/config.json").is_file():
            yield path


def prune(base, keep, apply=False, protect=None):
    if keep < 2:
        raise ValueError("Keep at least two complete backups")
    if base.is_symlink() or not (base / "ygopro-server.js").is_file():
        raise ValueError(f"Invalid live instance: {base}")
    base = base.resolve()
    older = sorted(candidates(base), reverse=True)[keep:]
    if not older:
        return
    # Abort on unknown PM2 state. A backup can belong to another process name.
    rows = json.loads(subprocess.check_output(["pm2", "jlist"]))
    if not isinstance(rows, list):
        raise ValueError("Invalid PM2 process list")
    used = set()
    for row in rows:
        env = row["pm2_env"]
        for key in ("pm_cwd", "pm_exec_path"):
            value = Path(env[key])
            if not value.is_absolute():
                raise ValueError(f"Invalid PM2 {key}")
            used.update((value, value.resolve()))
    for path in older:
        if path == protect or any(path == value or path in value.parents for value in used):
            print(f"Protected: {path}")
            continue
        print("Removing:" if apply else "Would remove:", path, flush=True)
        if apply:
            if path.is_symlink() or path.resolve().parent != base.parent or path.is_mount():
                raise ValueError(f"Backup changed: {path}")
            shutil.rmtree(path)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path)
    parser.add_argument("--keep", required=True, type=int)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--protect", type=Path)
    args = parser.parse_args()
    prune(args.base, args.keep, args.apply, args.protect.resolve() if args.protect else None)
