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
