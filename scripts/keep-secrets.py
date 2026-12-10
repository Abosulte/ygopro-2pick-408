import json
import sys
from pathlib import Path

previous, target, template = map(Path, sys.argv[1:])
old = json.loads(previous.read_text(encoding="utf-8"))
new = json.loads(target.read_text(encoding="utf-8"))
schema = json.loads(template.read_text(encoding="utf-8"))

def preserve(old, new, schema):
    for key, value in schema.items():
        existing = old.get(key)
        if isinstance(value, dict) and isinstance(existing, dict):
            preserve(existing, new[key], value)
        elif value == "__GENERATE__" and isinstance(existing, str) and existing and existing != value:
            new[key] = existing

preserve(old, new, schema)
target.write_text(json.dumps(new, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
