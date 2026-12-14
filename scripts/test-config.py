import json
import os
import runpy
import socket
import sqlite3
import subprocess
import sys
import tempfile
from copy import deepcopy
from pathlib import Path

build = runpy.run_path("config/generate-config.py")["build"]
for port in (4082, 2026):
    os.environ["PORT_4082"] = str(port)
    cfg, _ = build("config/config.json.example")
    assert cfg["port"] == port
    assert cfg["modules"]["http"]["port"] == 7924
    assert cfg["modules"]["windbot"]["port"] == 2400

os.environ["PORT_4082"] = "65536"
try:
    build("config/config.json.example")
except SystemExit:
    pass
else:
    raise AssertionError("out-of-range game port was accepted")

with sqlite3.connect("file:2pick/408.cdb?mode=ro", uri=True) as conn:
    assert conn.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
    assert conn.execute("SELECT COUNT(*) FROM datas").fetchone()[0] > 0

template = Path("config/config.json.example")
os.environ["PORT_4082"] = "2026"
generated, _ = build(template)
default_proxies = generated["modules"]["trusted_proxies"]
with tempfile.TemporaryDirectory(dir=".") as directory:
    old_path = Path(directory) / "old.json"
    new_path = Path(directory) / "new.json"
    for old_modules, expected in (
        ({"trusted_proxies": ["127.0.0.1/8", "192.0.2.10"]}, ["127.0.0.1/8", "192.0.2.10"]),
        ({"trusted_proxies": []}, []),
        ({}, default_proxies),
        ({"trusted_proxies": "192.0.2.10"}, default_proxies),
    ):
        old_path.write_text(json.dumps({"port": 4082, "modules": old_modules}), encoding="utf-8")
        new_path.write_text(json.dumps(generated), encoding="utf-8")
        subprocess.run(
            [sys.executable, "scripts/keep-secrets.py", old_path, new_path, template],
            check=True,
        )
        result = json.loads(new_path.read_text(encoding="utf-8"))
        assert result["modules"]["trusted_proxies"] == expected
        assert result["port"] == 2026

# Exercise actual socket reservations used at the deploy.sh cutover.
allocate = runpy.run_path("scripts/allocate-ports.py")["allocate"]
os.environ["PORT_4082"] = "65535"
maximum, _ = build(template)
assert maximum["port"] == 65535
assert maximum["modules"]["http"]["port"] == 7924

with socket.socket() as game_socket, socket.socket() as http_socket:
    game_socket.bind(("127.0.0.1", 0))
    http_socket.bind(("127.0.0.1", 0))
    game_port = game_socket.getsockname()[1]
    http_port = http_socket.getsockname()[1]

defaults = deepcopy(generated)
defaults["port"] = game_port
defaults["modules"]["http"]["port"] = http_port
fresh = deepcopy(defaults)
assert allocate(fresh, defaults, None, True) == (game_port, {("http",): http_port})

with socket.socket() as conflict:
    conflict.bind(("127.0.0.1", game_port))
    conflict.listen()
    try:
        allocate(deepcopy(defaults), defaults, None, True)
    except ValueError as error:
        assert f"Game port: cannot bind TCP port {game_port}" in str(error)
    else:
        raise AssertionError("a busy game port was silently accepted")

with socket.socket() as conflict:
    conflict.bind(("127.0.0.1", http_port))
    conflict.listen()
    first = deepcopy(defaults)
    game, listeners = allocate(first, defaults, None, True)
    assert game == game_port
    assigned = listeners[("http",)]
    assert abs(assigned - http_port) == 1
    assert first["modules"]["http"]["ssl"] == defaults["modules"]["http"]["ssl"]
    assert first["modules"]["neos"] == defaults["modules"]["neos"]
    assert first["modules"]["windbot"] == defaults["modules"]["windbot"]
    try:
        allocate(deepcopy(defaults), defaults, None, False)
    except ValueError as error:
        assert f"http: cannot bind TCP port {http_port}" in str(error)
    else:
        raise AssertionError("a busy explicit HTTP port was silently changed")

# The original default is now free, but upgrade keeps the deployed HTTP port.
upgrade = deepcopy(defaults)
assert allocate(upgrade, defaults, first, True) == (game_port, {("http",): assigned})

# Never let a stopped 4088 instance lose its assigned listeners.
from unittest.mock import patch
from contextlib import nullcontext
import errno

def occupied(port):
    if port in {7923, 7924, 7925, 7926}:
        raise OSError(errno.EADDRINUSE, "busy")
    return nullcontext()


with patch.dict(allocate.__globals__, bind_listener=occupied):
    for old_port in (4088, 7912, 7922, 7923, 2399):
        previous = deepcopy(generated)
        previous["modules"]["http"]["port"] = old_port
        assert allocate(deepcopy(generated), generated, previous, True)[1][("http",)] == 7927
        try:
            allocate(previous, generated, None, False)
        except ValueError:
            pass
        else:
            raise AssertionError("reserved local port accepted")
    # Existing PM2-owned listeners are reusable at preflight.
    assert allocate(deepcopy(generated), generated, None, True, {7924})[1][("http",)] == 7924

runtime = runpy.run_path("scripts/runtime.py")
with tempfile.TemporaryDirectory(dir=".") as directory, patch("shutil.which", return_value="/tools/bin/pm2"):
    root = Path(directory).resolve()
    base, stage = root / "live", root / "stage"
    (base / "config").mkdir(parents=True)
    (stage / "config").mkdir(parents=True)
    admin = json.dumps({"users": {"operator": {"enabled": True}}})
    (base / "config/admin_user.json").write_text(admin)
    old = deepcopy(generated)
    old["modules"]["trusted_proxies"] = ["192.0.2.2"]
    old["modules"]["local_flag"] = True
    (base / "config/config.json").write_text(json.dumps(old))
    os.environ["PORT_4082"] = str(game_port)
    runtime["plan"](base, "generated", 0, stage)
    migrated = json.loads((stage / "config/config.json").read_text(encoding="utf8"))
    assert migrated["modules"]["local_flag"] and migrated["port"] == game_port
    assert (stage / "config/admin_user.json").read_text() == admin
    local = build(template)[0]
    runtime["migrate"](old, local, json.loads(template.read_text(encoding="utf8")), "local")
    assert local["modules"]["trusted_proxies"] == ["192.0.2.2"]
    assert "local_flag" not in local["modules"]
    schema = json.loads(template.read_text(encoding="utf8"))
    def check_credentials(a, b, schema):
        count = 0
        for key, value in schema.items():
            if value == "__GENERATE__":
                assert a[key] == b[key]
                count += 1
            elif isinstance(value, dict):
                count += check_credentials(a[key], b[key], value)
        return count
    assert check_credentials(old, local, schema) == 9
    assert check_credentials(old, migrated, schema) == 9
    replacement = build(template)[0]
    expected = deepcopy(replacement)
    with patch.dict(os.environ, REPLACE_LOCAL_SECRETS="1"):
        runtime["migrate"](old, replacement, schema, "local")
    assert replacement == expected
    entry = {"name": "demo", "pid": 100, "pm2_env": {
        "pm_cwd": str(stage), "pm_exec_path": str(stage / "ygopro-server.js"), "status": "online"}}
    with patch("subprocess.check_output", return_value=json.dumps([entry])) as query:
        assert runtime["pm2"]("demo", stage) == 100
        assert query.call_args.args[0] == ["node", str(Path("scripts/pm2-state.cjs").resolve()), "/tools/bin/pm2"]
        assert query.call_args.kwargs["timeout"] > 0
        try:
            runtime["pm2"]("demo", base)
        except SystemExit:
            pass
        else:
            raise AssertionError("PM2 name accepted for unrelated working directory")
    for status in ("stopped", "errored", "launching", "stopping"):
        entry["pm2_env"]["status"] = status
        entry["pid"] = 0
        with patch("subprocess.check_output", return_value=json.dumps([entry])):
            for target, allow in ((base, True), (stage, False), (stage, True)):
                if target == stage and allow and status in ("stopped", "errored"):
                    assert runtime["pm2"]("demo", target, allow_stopped=True) is None
                    continue
                try:
                    runtime["pm2"]("demo", target, allow_stopped=allow)
                except SystemExit:
                    pass
                else:
                    raise AssertionError(f"Unexpected access for {target} in {status}")
    with patch("subprocess.check_output", return_value="[]"):
        assert runtime["pm2"]("demo", stage, allow_stopped=True) == 0
    with patch("subprocess.check_output", return_value=json.dumps([entry, entry])):
        try:
            runtime["pm2"]("demo", stage, allow_stopped=True)
        except SystemExit:
            pass
        else:
            raise AssertionError("Duplicate process names accepted")

    prune = runpy.run_path("scripts/prune-backups.py")["prune"]
    (base / "ygopro-server.js").touch()
    backups = [root / f"live.bak-2026120{i}-120000-123" for i in range(1, 6)]
    other = [root / "live.stage.abcdef12", root / "live.bak-custom", root / "live.bak-20261310-120000-123"]
    for item in backups + other:
        (item / "config").mkdir(parents=True)
        (item / "config/config.json").write_text("{}")
        (item / "ygopro-server.js").touch()
    entry["pm2_env"].update(pm_cwd=str(base), pm_exec_path=str(backups[1] / "ygopro-server.js"))
    # Unknown state must never be interpreted as "no owner" or "safe to delete".
    for result in (b"", b"[PM2] warning\n[]", b"[]\n[]", b"{}", b"[null]", b"[{}]",
                   json.dumps([{**entry, "pid": True}]), json.dumps([{**entry, "name": None}]),
                   json.dumps([{**entry, "pm2_env": {**entry["pm2_env"], "pm_cwd": "relative"}}]),
                   subprocess.CalledProcessError(1, "node"), subprocess.TimeoutExpired("node", 20)):
        with patch("subprocess.check_output", side_effect=[result, result]):
            for operation in (lambda: runtime["pm2"]("demo", base), lambda: prune(base, 2, True)):
                try:
                    operation()
                except SystemExit as error:
                    assert "PM2" in str(error)
                else:
                    raise AssertionError("Unknown PM2 state was accepted")
                assert all(path.exists() for path in backups)
    with patch("subprocess.check_output", return_value=json.dumps([entry])):
        try:
            prune(base, 1, True)
        except ValueError:
            pass
        else:
            raise AssertionError("Unsafe backup count accepted")
        prune(base, 2)
        assert all(path.exists() for path in backups)
        prune(base, 2, True, backups[0])
        assert not backups[2].exists()
        assert all(path.exists() for path in [base, backups[0], backups[1], *backups[3:], *other])
