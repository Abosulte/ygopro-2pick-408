"""Malformed recovery data must fail before the process announces a port."""
import base64
import hashlib
import subprocess
import sys

args = [sys.argv[1], "0", "0", "0", "1", "5", "F", "F", "8000", "5", "1", "180", "0"]
prefix = b"Abosulte/ygopro-408/room-rules"


def token(version, flags):
    data = bytes(range(20)) + bytes((version, flags))
    return base64.b64encode(data + hashlib.sha256(prefix + data).digest()[:10]).decode()


valid = token(1, 3)
bad = "B" + valid[1:]
for invalid in ("", "!!!!", "=" * 44, base64.b64encode(bytes(32)).decode(),
                valid[:-1], bad, token(1, 4), token(2, 0)):
    run = subprocess.run([*args, valid, invalid], capture_output=True, timeout=5)
    assert run.returncode == 1 and not run.stdout and b"408 recovery seed" in run.stderr, run
print("408 rejects malformed recovery before listen")
