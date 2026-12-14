"""PM2 ownership, listener checks and isolated staging for the Linux deployment."""
import json
import os
from pathlib import Path
import runpy
import secrets
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from urllib.request import build_opener, ProxyHandler

ROOT = Path(__file__).resolve().parents[1]
TEMPLATE = ROOT / "config/config.json.example"
allocator = runpy.run_path(str(ROOT / "scripts/allocate-ports.py"))
generate = runpy.run_path(str(ROOT / "config/generate-config.py"))["build"]
migrate = runpy.run_path(str(ROOT / "scripts/keep-secrets.py"))["migrate"]


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def pm2_list():
    """Fail closed on an unreadable list, including during backup cleanup."""
    cli = shutil.which("pm2")
    if not cli:
        raise SystemExit("找不到 PM2，请检查实例 .runtime 和 PATH。")
    try:
        data = subprocess.check_output(["node", str(ROOT / "scripts/pm2-state.cjs"), cli], timeout=20)
        rows = json.loads(data)
    except subprocess.TimeoutExpired:
        raise SystemExit("读取 PM2 进程列表超时，请检查守护进程和 PM2_HOME。") from None
    except (OSError, subprocess.CalledProcessError, ValueError):
        raise SystemExit("无法读取 PM2 进程列表，请核对 Node、PM2 版本和 PM2_HOME。") from None
    if not isinstance(rows, list):
        raise SystemExit("PM2 进程列表格式错误。")
    for row in rows:
        env = row.get("pm2_env") if isinstance(row, dict) else None
        if (not isinstance(env, dict) or not isinstance(row.get("name"), str) or not row["name"]
                or type(row.get("pid")) is not int or row["pid"] < 0
                or not isinstance(env.get("status"), str) or not env["status"]
                or not all(isinstance(env.get(k), str) and Path(env[k]).is_absolute()
                           for k in ("pm_cwd", "pm_exec_path"))):
            raise SystemExit("PM2 进程条目缺少有效的名称、PID、状态或绝对路径，请检查 PM2。")
    return rows


def pm2(name, base, *, allow_stopped=False):
    """Return a positive owner PID, 0 for no entry, or None for a recoverable stopped entry."""
    rows = [entry for entry in pm2_list() if entry["name"] == name]
    if not rows:
        return 0
    env = rows[0]["pm2_env"]
    if (len(rows) != 1 or Path(env["pm_cwd"]).resolve() != base.resolve()
            or Path(env["pm_exec_path"]).resolve() != (base / "ygopro-server.js").resolve()):
        raise SystemExit(f"PM2 name {name} does not uniquely identify {base}/ygopro-server.js")
    pid = rows[0]["pid"]
    if allow_stopped and env["status"] in ("stopped", "errored") and pid == 0:
        return None
    if env["status"] != "online" or pid <= 0:
        raise SystemExit(f"PM2 instance {name} is not online. Check its state before switching.")
    return pid


def listening(pid):
    if not pid:
        return set()
    sockets = set()
    for fd in Path(f"/proc/{pid}/fd").iterdir():
        try:
            sockets.add(os.readlink(fd))
        except FileNotFoundError:
            pass
    ports = set()
    for family in ("tcp", "tcp6"):
        table = Path(f"/proc/{pid}/net/{family}")
        if not table.exists():
            continue
        for line in table.read_text().splitlines()[1:]:
            columns = line.split()
            if columns[3] == "0A" and f"socket:[{columns[9]}]" in sockets:
                ports.add(int(columns[1].split(":")[1], 16))
    return ports


def plan(base, source, pid, stage=None):
    previous = base / "config/config.json"
    old = read(previous) if previous.exists() else {}
    defaults = (stage or base) / "data/default_config.json"
    cfg = read(ROOT / "config/config.json") if source == "local" else generate(TEMPLATE)[0]
    if old:
        migrate(old, cfg, read(TEMPLATE), source)
    if cfg.get("hostinfo", {}).get("mode", 0) not in (0, 1):
        raise SystemExit("4082 supports only single and match mode")
    if (base / "config/admin_user.json").exists():
        read(base / "config/admin_user.json")
    game, ports = allocator["allocate"](cfg, read(defaults if defaults.exists() else TEMPLATE),
                                        old, source == "generated", listening(pid))
    print("TCP", game, {'.'.join(k): v for k, v in ports.items()})
    if stage:
        dst = stage / "config"
        if (base / "config").is_dir():
            shutil.copytree(base / "config", dst, dirs_exist_ok=True, symlinks=True)
        output = dst / "config.json"
        if output.is_symlink():
            raise SystemExit("Cannot safely replace linked config.json")
        output.write_text(json.dumps(cfg, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        output.chmod(0o600)


def receive(sock, n):
    data = bytearray()
    while len(data) < n:
        part = sock.recv(n - len(data))
        if not part:
            raise ConnectionError("room closed")
        data.extend(part)
    return data


def room(cfg, password, reject=False):
    def text(value):
        return value.encode("utf-16-le").ljust(40, b"\0")
    def packet(kind, data):
        return struct.pack("<HB", len(data) + 1, kind) + data
    with socket.create_connection(("127.0.0.1", cfg["port"]), timeout=4) as sock:
        info = packet(16, text("probe" + secrets.token_hex(4)))
        sock.sendall(info[:1])
        time.sleep(.025)
        sock.sendall(info[1:] + packet(18, struct.pack("<H2xI", cfg.get("version", 4962), 0) + text(password)))
        for _ in range(32):
            response = receive(sock, int.from_bytes(receive(sock, 2), "little"))
            if not response:
                raise ValueError("empty room response")
            if response[0] == 18:
                if reject:
                    raise ValueError("unsupported mode admitted")
                return
            if reject and response[0] == 25 and "4088".encode("utf-16-le") in response:
                return
            if response[0] == 2:
                break
    raise ValueError("room probe did not receive the expected response")


def ready(cfg, proc=None, join=True):
    opener = build_opener(ProxyHandler({}))
    http = cfg["modules"]["http"]["port"]
    deadline = time.monotonic() + 30
    while True:
        if proc and proc.poll() is not None:
            raise SystemExit("Staged server stopped unexpectedly")
        try:
            with opener.open(f"http://127.0.0.1:{http}/api/getrooms", timeout=2) as result:
                if not isinstance(json.load(result).get("rooms"), list):
                    raise ValueError("unexpected room API response")
            with socket.create_connection(("127.0.0.1", cfg["port"]), timeout=2):
                pass
            break
        except (OSError, ValueError):
            if not join or time.monotonic() > deadline:
                raise
            time.sleep(.4)
    if join:
        room(cfg, "probe" + secrets.token_hex(5))


def smoke(stage):
    # No production config, plugins, credentials or writable state shared with the live instance.
    with tempfile.TemporaryDirectory(dir=stage) as directory:
        root = Path(directory)
        for item in stage.iterdir():
            if item.suffix == ".js" or item.name in ("data", "data-manager", "msg-polyfill", "node_modules", "ygopro"):
                (root / item.name).symlink_to(item, target_is_directory=item.is_dir())
        for name in ("config", "logs", "decks", "replays", "plugins"):
            (root / name).mkdir()
        cfg = generate(TEMPLATE)[0]
        cfg["bind"] = "127.0.0.1"
        cfg["modules"]["dialogues"].update(enabled=False, get=False)
        with socket.socket() as a, socket.socket() as b:
            for sock in (a, b):
                sock.bind(("127.0.0.1", 0))
            cfg["port"] = a.getsockname()[1]
            cfg["modules"]["http"]["port"] = b.getsockname()[1]
        (root / "config/config.json").write_text(json.dumps(cfg), encoding="utf-8")
        proc = subprocess.Popen(["node", "ygopro-server.js"], cwd=root)
        try:
            ready(cfg, proc)
            for password in ("T#probe", "TAG#probe", "025TF8000,5,1"):
                room(cfg, password, reject=True)
        finally:
            proc.terminate()
            try:
                proc.wait(5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()


def inventory(base):
    # Never expire the only recoverable copy of a config, deck or replay automatically.
    releases = [entry for entry in base.parent.iterdir()
                if entry.name.startswith(base.name + ".bak-") and entry.is_dir()]
    stages = [entry for entry in base.parent.iterdir()
              if entry.name.startswith(base.name + ".stage.") and entry.is_dir()]
    rules = list((base / "ygopro").glob("rules.backup.*"))
    usage = shutil.disk_usage(base)
    print(f"Instance backups: {len(releases)}, rules backups: {len(rules)}, "
          f"disk free: {usage.free / 2**30:.1f} GiB")
    if stages:
        print(f"{len(stages)} staging directories found. Check deployment status before cleanup:", *stages,
              sep="\n", file=sys.stderr)
    if len(releases) > 3 or len(rules) > 3 or usage.free < usage.total / 10:
        print(f"Review backups for {base}. Verify recovery before archiving older copies.",
              file=sys.stderr)


if __name__ == "__main__":
    command, directory, *args = sys.argv[1:]
    base = Path(directory).resolve()
    if command == "smoke":
        smoke(base)
    elif command == "plan":
        source, name, *stage = args
        pid = pm2(name, base, allow_stopped=os.environ.get("ALLOW_STOPPED") == "1")
        plan(base, source, pid or 0, Path(stage[0]).resolve() if stage else None)
    elif command == "deploy-owner":
        pid = pm2(args[0], base, allow_stopped=os.environ.get("ALLOW_STOPPED") == "1")
        print("stopped" if pid is None else pid)
    elif command == "inventory":
        inventory(base)
    elif command == "owner":
        print(pm2(args[0], base))
    elif command in ("ready", "health"):
        cfg = read(base / "config/config.json")
        ready(cfg, join=command == "ready")
        if args:
            pid = pm2(args[0], base)
            if cfg["port"] not in listening(pid):
                raise SystemExit("PM2 is not serving the requested game port")
            runtime = base / ".runtime"
            if runtime.is_symlink() and not Path(f"/proc/{pid}/exe").samefile(runtime / "bin/node"):
                raise SystemExit("PM2 is not using the installed Node runtime")
    else:
        raise SystemExit("Unknown runtime command")
