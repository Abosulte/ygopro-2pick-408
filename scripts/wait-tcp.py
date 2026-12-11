import socket
import sys
import time

port = int(sys.argv[1])
for attempt in range(30):
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            break
    except OSError:
        time.sleep(1)
else:
    raise SystemExit(f"TCP port {port} did not become ready")
