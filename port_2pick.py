#!/usr/bin/env python3
"""Apply the 408 draft patches to fresh upstream checkouts and bundle the Lua rules."""
import argparse
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess


def read(path):
    return Path(path).read_text(encoding="utf-8")


def write(path, text):
    Path(path).write_bytes(text.encode("utf-8"))


def patch_special_lua(root, pack):
    rules = os.path.join(pack, "2pick")
    db = os.path.join(rules, "408.cdb")
    with sqlite3.connect(Path(db).resolve().as_uri() + "?mode=ro", uri=True) as conn:
        rows = conn.execute("SELECT id, ot, type, level & 255 FROM datas ORDER BY id").fetchall()
    if not rows:
        raise SystemExit("2pick: empty draft database")
    cards = "local draft_cards = {\n" + "".join(
        "{%d,%d,%d,%d},\n" % row for row in rows
    ) + "}\n"
    def inline(match):
        name = match.group(2)
        return match.group("assignment") + "(function()\n" + read(os.path.join(rules, name + ".lua")) + "\nend)()"
    pick = re.sub(r'(?m)^(?P<assignment>[ \t]*local +\w+\s*=\s*)require\("\./2pick/([a-z]+)"\)', inline, read(os.path.join(rules, "pick.lua")))
    path = os.path.join(root, "expansions", "script", "special.lua")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if "EFFECT_DISABLE_FIELD" in pick:
        raise ValueError("Zone rule belongs to the 408 core, not the draft script")
    write(path, "do\n" + cards + pick + "\nAuxiliary.Load2PickRule()\nend\n")
    print("  [OK] special.lua: 2pick 规则挂载（expansions/script/）")
    print("[改] %s" % path)


# ---------------------------------------------------------------------------
def copy_resources(root, pack):
    src = os.path.join(pack, "2pick")
    dst = os.path.join(root, "2pick")
    if not os.path.isdir(src):
        raise SystemExit("[失败] 部署包里没有 2pick/：%s" % src)
    os.makedirs(dst, exist_ok=True)
    for name in sorted(os.listdir(src)):
        if ".bak" in name or name.startswith("backup-"):
            continue
        p = os.path.join(src, name)
        if os.path.isfile(p):
            shutil.copy2(p, os.path.join(dst, name))
            print("[资源] 2pick/%s" % name)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="ygopro server 分支源码根目录（例如 /root/ygopro-2pick/src）")
    ap.add_argument("--pack", default=os.path.dirname(os.path.abspath(__file__)),
                    help="部署包目录（含 2pick/ 资源）")
    a = ap.parse_args()
    root = os.path.abspath(a.root)
    pack = os.path.abspath(a.pack)
    print("目标源码：%s" % root)
    patches = [(Path(root) / "ocgcore", "core"), (Path(root), "server")]
    for flags in (["--check"], []):
        for directory, name in patches:
            patch = Path(pack) / "scripts" / (name + ".patch")
            subprocess.run(["git", "apply", *flags, str(patch)], cwd=directory, check=True)
    header = read(Path(root) / "ocgcore/common.h")
    if "DUEL_FIRST_TURN_DRAW" in header or "DUEL_DISABLE_EXTRA_MONSTER_ZONES" in header:
        raise ValueError("Private 408 options must not be defined")
    shutil.copyfile(Path(pack) / "native/rules408.h", Path(root) / "ocgcore/rules408.h")
    expected = {"MSG_SAVE_PICK_DECK": 220,
                "MSG_RESET_TIME": 221, "MSG_PICK_LOG": 222, "MSG_PICK_EXILE": 223}
    definitions = re.findall(r"^#define\s+((?:DUEL|MSG)_\w+)\s+(0[xX][0-9a-fA-F]+|\d+)\b", header, re.M)
    for key, number in expected.items():
        matches = [name for name, value in definitions
                   if name.startswith(key.split("_")[0] + "_") and int(value, 0) == number]
        if matches != [key]:
            raise ValueError(f"Review {key} value {number}: {matches}")
    patch_special_lua(root, pack)
    copy_resources(root, pack)


if __name__ == "__main__":
    main()
