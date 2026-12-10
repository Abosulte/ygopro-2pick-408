import os
import runpy
import sqlite3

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
