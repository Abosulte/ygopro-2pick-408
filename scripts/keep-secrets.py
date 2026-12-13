"""Migrate operator settings before calculating the new set of listeners."""
import json
import os
import sys
from pathlib import Path


def overlay(dst, src):
    for key, value in src.items():
        if isinstance(value, dict) and isinstance(dst.get(key), dict):
            overlay(dst[key], value)
        else:
            dst[key] = value


def preserve(old, new, schema):
    for key, value in schema.items():
        existing = old.get(key)
        if isinstance(value, dict) and isinstance(existing, dict):
            preserve(existing, new.setdefault(key, {}), value)
        elif value == "__GENERATE__" and isinstance(existing, str) and existing and existing != value:
            new[key] = existing


def migrate(old, new, schema, source):
    if source == "generated":
        # Defaults fill new fields. Preserve operator overrides except for deployment inputs.
        fixed = {key: new[key] for key in ("port", "version")}
        welcome = new["modules"]["welcome"]
        default_proxies = new["modules"]["trusted_proxies"]
        overlay(new, old)
        new.update(fixed)
        new["hostinfo"]["no_check_deck"] = True
        new["modules"]["replay_delay"] = False
        new["modules"]["trusted_proxies"] = default_proxies
        if os.getenv("WELCOME"):
            new["modules"]["welcome"] = welcome
    elif os.getenv("REPLACE_LOCAL_SECRETS") == "1":
        return
    preserve(old, new, schema)
    proxies = old.get("modules", {}).get("trusted_proxies")
    if isinstance(proxies, list) and all(isinstance(entry, str) for entry in proxies):
        new.setdefault("modules", {})["trusted_proxies"] = proxies


if __name__ == "__main__":
    previous, target, template = map(Path, sys.argv[1:4])
    old, new, schema = (json.loads(path.read_text(encoding="utf-8"))
                        for path in (previous, target, template))
    migrate(old, new, schema, sys.argv[4] if len(sys.argv) > 4 else "generated")
    target.write_text(json.dumps(new, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
