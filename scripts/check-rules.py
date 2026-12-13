"""Check the draft data against the installed card database and effective 408 list."""
import json
from pathlib import Path
import re
import sqlite3
import sys


def load(path):
    with sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True) as db:
        if db.execute("PRAGMA quick_check").fetchone() != ("ok",):
            raise ValueError(f"Invalid database: {path}")
        return {code: (kind, level, name) for code, kind, level, name in db.execute(
            "SELECT d.id,d.type,d.level & 255,t.name FROM datas d LEFT JOIN texts t ON t.id=d.id")}


def validate(rules, game=None):
    def raw(name):
        return (rules / name).read_text(encoding="utf-8-sig")

    pool = load(rules / "408.cdb")
    names = {int(key): value for key, value in
             (line.split(" ", 1) for line in raw("cardnames.txt").splitlines() if line.strip())}
    for code, (_, _, name) in pool.items():
        if not name or names.get(code) != " ".join(name.split()):
            raise ValueError(f"Review draft name for {code}")
    packs = re.findall(r"^\s*\{([\d,\s]+)\}", raw("combo.lua"), re.M)
    if len(packs) < 5:
        raise ValueError("Two choices, two replacements and an excluded previous pack require 5 packs")
    required = set()
    for pack in packs:
        ids = re.findall(r"\d+", pack)
        if not 3 <= len(ids) <= 6:
            raise ValueError(f"Expected 3 to 6 cards in pack: {pack}")
        required.update(map(int, ids))
    pairs = re.findall(r"\[(\d+)\]\s*=\s*\{([^}]*)}", raw("ritual.lua"))
    if not pairs:
        raise ValueError("Missing ritual pairs")
    first, second = raw("ritual.lua").split("spell_to_monster =", 1)
    def relation(text):
        return {(int(k), int(v)) for k, values in re.findall(r"\[(\d+)\]\s*=\s*\{([^}]*)}", text)
                for v in re.findall(r"\d+", values)}
    if relation(first) != {(b, a) for a, b in relation(second)}:
        raise ValueError("Ritual pairs do not agree in both directions")
    for key, values in pairs:
        required.add(int(key))
        required.update(map(int, re.findall(r"\d+", values)))
    fixed = re.search(r"COMBO_ADD_CARDS\s*=\s*\{([^}]+)}", raw("pick.lua"))
    required.update(map(int, re.findall(r"\d+", fixed[1])))
    if not pool or required - pool.keys():
        raise ValueError(f"Invalid draft pool, missing IDs: {sorted(required - pool.keys())}")
    schema = json.loads(raw("limits.json"))
    limits = {}
    for limit, key in enumerate(("forbidden", "limit1", "limit2")):
        block = re.search(r"L\." + key + r"\s*=\s*\{([^}]*)}", raw("limits.lua"))
        ids = set(map(int, re.findall(r"\[(\d+)\]\s*=\s*true", block[1])))
        if ids != set(map(int, schema[key])) or limits.keys() & ids:
            raise ValueError(f"Review {key} in limits.lua and limits.json")
        limits.update(dict.fromkeys(ids, limit))
    if game:
        cards = load(game / "cards.cdb")
        conflicts = [code for code, values in pool.items() if cards.get(code, ())[:2] != values[:2]]
        if conflicts:
            raise ValueError(f"Missing or incompatible runtime cards: {conflicts}")
        override = game / "expansions/lflist.conf"
        banlist = (override if override.exists() else game / "lflist.conf").read_text(encoding="utf-8-sig")
        if re.findall(r"^!(.*)$", banlist, re.M) != ["2006.3.1"]:
            raise ValueError("Review changed 408 list order")
        live = {int(k): int(v) for k, v in re.findall(r"^(\d+) +([012])\b", banlist, re.M)}
        if limits != live:
            raise ValueError(f"Review changed banlist: {sorted(live.items() ^ limits.items())}")
        print(f"Runtime cards: {len(cards)}")
    print(f"Draft cards: {len(pool)}, packs: {len(packs)}, limits: {len(limits)}, names: {len(names)}")


if __name__ == "__main__":
    validate(Path(__file__).resolve().parents[1] / "2pick", Path(sys.argv[1]) if len(sys.argv) > 1 else None)
