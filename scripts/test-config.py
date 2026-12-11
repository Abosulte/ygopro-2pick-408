import json
import os
import runpy
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

build = runpy.run_path("config/generate-config.py")["build"]
for port in (4082, 2026):
    os.environ["PORT_4082"] = str(port)
    cfg, _ = build("config/config.json.example")
    assert cfg["port"] == port
    assert cfg["modules"]["http"]["port"] == port + 3842

os.environ["PORT_4082"] = "65535"
try:
    build("config/config.json.example")
except SystemExit:
    pass
else:
    raise AssertionError("overflowing service ports were accepted")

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
