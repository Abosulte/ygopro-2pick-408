"""Apply the transport and draft room changes before npm run build."""
import subprocess
import sys
from pathlib import Path

if __name__ == "__main__":
    source = Path(sys.argv[1]).resolve()
    patch = Path(__file__).resolve().with_name("srvpro.patch")
    if source.name != "ygopro-server.coffee":
        raise SystemExit("Pass ygopro-server.coffee and rebuild srvpro after patching.")
    for options in (["--check"], []):
        subprocess.run(["git", "apply", *options, str(patch)], cwd=source.parent, check=True)
