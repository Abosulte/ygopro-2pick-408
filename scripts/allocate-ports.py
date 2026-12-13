"""Allocate TCP listeners for the srvpro process started by deploy.sh."""
import argparse
import errno
import json
import socket
import os
from contextlib import ExitStack
from pathlib import Path


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def listener_ports(config, defaults):
    modules = config.get("modules", {})
    default_modules = defaults["modules"]
    http = modules.get("http", {})
    yield ("http",), http.get("port", default_modules["http"]["port"])
    bot = modules.get("windbot", {})
    if bot.get("enabled") and bot.get("spawn"):
        yield ("windbot",), bot.get("port", default_modules["windbot"]["port"])
    for path in (("http", "ssl"), ("neos",)):
        actual = modules
        default = default_modules
        for key in path:
            actual = actual.get(key, {})
            default = default[key]
        if actual.get("enabled", default["enabled"]):
            yield path, actual.get("port", default["port"])


def set_port(config, path, port):
    section = config.setdefault("modules", {})
    for key in path:
        section = section.setdefault(key, {})
    section["port"] = port


def valid_port(port):
    return type(port) is int and 1 <= port <= 65535


def configure_probe(sock):
    if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
    else:
        # Match the Node listener so recently closed connections do not force renumbering.
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)


def bind_listener(port):
    # Node listens on the dual-stack wildcard when IPv6 is available.
    if socket.has_ipv6:
        sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        try:
            configure_probe(sock)
            sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
            sock.bind(("::", port))
            sock.listen(1)
            return sock
        except OSError as error:
            sock.close()
            if error.errno not in (errno.EAFNOSUPPORT, errno.EADDRNOTAVAIL, errno.EPROTONOSUPPORT):
                raise
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        configure_probe(sock)
        sock.bind(("0.0.0.0", port))
        sock.listen(1)
        return sock
    except OSError:
        sock.close()
        raise


def nearby(port):
    yield port
    for distance in range(1, 129):
        for candidate in (port + distance, port - distance):
            if valid_port(candidate):
                yield candidate


def reserved_ports():
    ports = {4088, 7912, 7922, 7923, 2399}
    for text in os.getenv("RESERVED_PORTS_4082", "").replace(",", " ").split():
        port = int(text)
        if not valid_port(port):
            raise ValueError(f"Invalid reserved port: {text}")
        ports.add(port)
    return ports


def allocate(config, defaults, previous, automatic, owned=()):
    game = config.get("port", defaults["port"])
    listeners = dict(listener_ports(config, defaults))
    prior = dict(listener_ports(previous, defaults)) if previous else {}
    with ExitStack() as reservations:
        used = reserved_ports()

        def reserve(port, label, required=False):
            if not valid_port(port):
                if required:
                    raise ValueError(f"{label}: invalid TCP port {port!r}")
                return False
            try:
                if port in used:
                    raise OSError(errno.EADDRINUSE, "reserved or already assigned")
                if port in owned:
                    used.add(port)
                    return True
                sock = bind_listener(port)
            except OSError as error:
                if not required and (
                    error.errno in (errno.EADDRINUSE, errno.EACCES)
                    or getattr(error, "winerror", None) in (10013, 10048)
                ):
                    return False
                raise ValueError(f"{label}: cannot bind TCP port {port}: {error}") from error
            reservations.enter_context(sock)
            used.add(port)
            return True

        reserve(game, "Game port", required=True)
        chosen = {}
        if automatic:
            # Reuse old listeners first so a new listener cannot claim their ports.
            for path in listeners:
                old_port = prior.get(path)
                if valid_port(old_port) and reserve(old_port, ".".join(path)):
                    chosen[path] = old_port
        for path, preferred in listeners.items():
            if path in chosen:
                continue
            label = ".".join(path)
            if not automatic:
                reserve(preferred, label, required=True)
                chosen[path] = preferred
                continue
            if not valid_port(preferred):
                raise ValueError(f"{label}: invalid default TCP port {preferred!r}")
            for candidate in nearby(preferred):
                if reserve(candidate, label):
                    chosen[path] = candidate
                    break
            else:
                raise ValueError(f"{label}: no free TCP port within 128 of {preferred}")
        if automatic:
            for path, port in chosen.items():
                set_port(config, path, port)
        return game, chosen


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("config", type=Path)
    parser.add_argument("defaults", type=Path)
    parser.add_argument("previous", type=Path)
    parser.add_argument("source", choices=("generated", "local"))
    args = parser.parse_args()
    config = read_json(args.config)
    previous = read_json(args.previous) if args.source == "generated" and args.previous.is_file() else None
    try:
        game, listeners = allocate(config, read_json(args.defaults), previous, args.source == "generated")
    except ValueError as error:
        parser.exit(1, f"Port allocation failed: {error}\n")
    if args.source == "generated":
        args.config.write_text(json.dumps(config, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"  TCP game: {game}")
    for path, port in listeners.items():
        print(f"  TCP modules.{'.'.join(path)}: {port}")


if __name__ == "__main__":
    main()
