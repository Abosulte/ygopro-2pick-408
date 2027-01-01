"""Verify pinned sources or prepare a candidate lock. Only --update follows branches."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
LOCK = ROOT / "upstream.lock"
REPOS = {
    "SRVPRO_COMMIT": ("https://github.com/mycard/srvpro.git", "master"),
    "YGOPRO_SHA": ("https://github.com/mycard/ygopro.git", "server"),
    "CORE_SHA": ("https://github.com/mycard/ygopro-core", "master"),
    "SCRIPTS_SHA": ("https://github.com/mycard/ygopro-scripts", "master"),
    "RESOURCES_SHA": ("https://github.com/Abosulte/ygopro-scripts", "408"),
    "YUANSHU_SHA": ("https://github.com/Abosulte/ygopro-scripts", "408yuanshu"),
}
LINKS = {"CORE_SHA": "ocgcore", "SCRIPTS_SHA": "script"}


def git(directory, *args, remote=False):
    for attempt in range(3):
        try:
            return subprocess.check_output(
                ["git", "-c", "core.autocrlf=false", "-c", "http.lowSpeedLimit=256",
                 "-c", "http.lowSpeedTime=45", *args], cwd=directory,
                encoding="utf-8", env={**os.environ, "GIT_TERMINAL_PROMPT": "0"}).strip()
        except subprocess.CalledProcessError:
            if not remote or attempt == 2:
                raise
            time.sleep(3 * (attempt + 1))


def sha(value):
    if not re.fullmatch("[0-9a-f]{40}", value):
        raise ValueError(f"Invalid commit {value!r}")
    return value


def read_lock(path):
    rows = [line.split("=") for line in path.read_text().splitlines()]
    if [row[0] for row in rows] != list(REPOS):
        raise ValueError("Unexpected lock keys or order")
    return {key: sha(value) for key, value in rows}


def checkout(directory, key, rev, *paths):
    directory.mkdir(parents=True, exist_ok=True)
    if any(directory.iterdir()):
        raise ValueError(f"Expected empty directory: {directory}")
    git(directory, "init", "-q")
    git(directory, "remote", "add", "origin", REPOS[key][0])
    flags = []
    if paths:
        git(directory, "sparse-checkout", "set", "--no-cone", *paths)
        flags.append("--filter=blob:none")
    sha(rev)
    try:
        git(directory, "fetch", "-q", "--depth=1", *flags, "origin", rev, remote=True)
    except subprocess.CalledProcessError:
        if paths:
            raise
        print(f"{key}: shallow fetch failed, retrying with branch history")
        git(directory, "fetch", "-q", "--no-tags", "origin", remote=True)
    git(directory, "checkout", "-q", "--detach", rev, remote=True)
    if git(directory, "rev-parse", "HEAD") != rev:
        raise ValueError(f"{key} commit mismatch")


def gitlinks(server):
    result = {}
    for key, folder in LINKS.items():
        url = git(server, "config", "-f", ".gitmodules", "--get", f"submodule.{folder}.url")
        if git(server, "config", "-f", ".gitmodules", "--get", f"submodule.{folder}.path") != folder:
            raise ValueError(f"Review changed submodule path: {folder}")
        mode, kind, commit, name = git(server, "ls-tree", "HEAD", folder).split()
        if (mode, kind, name) != ("160000", "commit", folder) or re.sub(r"\.git$", "", url) != REPOS[key][0]:
            raise ValueError(f"Review changed submodule {folder} at {url}")
        result[key] = sha(commit)
    return result


def advances(directory, url, branch, current, head):
    """A lagging or diverged GitHub mirror must never move the lock backward."""
    directory.mkdir()
    git(directory, "init", "-q")
    git(directory, "fetch", "-q", "--filter=blob:none", url, "refs/heads/" + branch if branch else sha(head), remote=True)
    if git(directory, "rev-parse", "FETCH_HEAD") != head:
        raise ValueError("Branch changed during update check. Retry on the new head.")
    result = subprocess.run(
        ["git", "merge-base", "--is-ancestor", current, head],
        cwd=directory, capture_output=True, text=True, env={**os.environ, "LC_ALL": "C"},
    )
    if result.returncode in (0, 1):
        return result.returncode == 0
    # Fetching full branch history includes all ancestors of head. An absent
    # current commit means this mirror has not caught up to the deployed pin.
    if result.returncode == 128 and "Not a valid commit name" in result.stderr:
        return False
    result.check_returncode()


def checked_links(server, locks, temp):
    links = gitlinks(server)
    for key, head in links.items():
        if head != locks[key] and not advances(Path(temp) / key, REPOS[key][0], None, locks[key], head):
            raise ValueError(f"Review non-forward server gitlink: {key} {locks[key]} -> {head}")
    return links


def update():
    locks = read_lock(LOCK)
    with tempfile.TemporaryDirectory() as temp:
        server = Path(temp) / "server"
        for key, (url, branch) in REPOS.items():
            if key in LINKS:  # Only the server gitlinks select the core and scripts.
                continue
            head = sha(git(temp, "ls-remote", "--exit-code", url, "refs/heads/" + branch,
                           remote=True).split()[0])
            if head == locks[key]:
                continue
            if not advances(Path(temp) / key, url, branch, locks[key], head):
                print(f"::warning::{key} GitHub head {head} does not descend from {locks[key]}; keeping pin")
                continue
            if key == "YGOPRO_SHA":
                checkout(server, key, head, "/.gitmodules")
                locks.update(checked_links(server, locks, temp))
            locks[key] = head
    LOCK.write_bytes("".join(f"{k}={locks[k]}\n" for k in REPOS).encode("ascii"))


def verify_sources(server):
    premake = (server / "gframe/premake5.lua").read_text(encoding="utf-8").split("\nelse\n")[0]
    cpp = set(re.findall(r'"([^"]+\.cpp)"', premake))
    cmake = set(re.findall(r"\$\{gframe\}/([\w_]+\.cpp)", (ROOT / "native/engine.cmake").read_text(encoding="utf-8")))
    summary = f"gframe/premake5.lua ({len(cpp)}), native/engine.cmake ({len(cmake)})"
    if not cpp or not cmake:
        raise ValueError(f"Cannot parse server source list: {summary}. Review file format.")
    if cpp != cmake:
        raise ValueError(f"Server sources differ: {summary}. Only upstream: {sorted(cpp - cmake)}, "
                         f"only CMake: {sorted(cmake - cpp)}")


def verify(server):
    verify_sources(server)
    lock = read_lock(LOCK)
    if git(server, "rev-parse", "HEAD") != lock["YGOPRO_SHA"]:
        raise ValueError("server revision mismatch")
    for key, commit in gitlinks(server).items():
        if commit != lock[key]:
            raise ValueError(f"server gitlink mismatch: {key}")


def fetch(base, local_resources=False):
    locks = read_lock(LOCK)
    server = base / "src"
    checkout(base, "SRVPRO_COMMIT", locks["SRVPRO_COMMIT"])
    checkout(server, "YGOPRO_SHA", locks["YGOPRO_SHA"])
    verify(server)
    for key, folder in LINKS.items():
        checkout(server / folder, key, locks[key])
        print(f"{folder} = {locks[key]}")
    if not local_resources:
        checkout(base / "resources408", "RESOURCES_SHA", locks["RESOURCES_SHA"])


def accept():
    import base64
    data = base64.b64decode(os.environ["CANDIDATE_LOCK"], validate=True)
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / "upstream.lock"
        path.write_bytes(data)
        pins = read_lock(path)
        if data != "".join(f"{key}={pins[key]}\n" for key in REPOS).encode("ascii"):
            raise ValueError("Unexpected candidate encoding")
    if git(ROOT, "ls-remote", "--exit-code", "origin", "refs/heads/" + os.environ["BASE"], remote=True).split()[0] != git(ROOT, "rev-parse", "HEAD"):
        raise SystemExit("Default branch changed during validation. Retry with the latest base.")
    LOCK.write_bytes(data)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--update", action="store_true")
    action.add_argument("--verify-server", type=Path)
    action.add_argument("--accept", action="store_true")
    action.add_argument("--fetch", type=Path)
    parser.add_argument("--local-resources", action="store_true")
    args = parser.parse_args()
    if args.update:
        update()
    elif args.fetch:
        fetch(args.fetch.resolve(), args.local_resources)
    elif args.accept:
        accept()
    else:
        verify(args.verify_server.resolve())
