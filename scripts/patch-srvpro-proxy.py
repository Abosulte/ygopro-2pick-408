"""Adapt the pinned srvpro runtime to shared TCP proxies."""
import re
import sys
from pathlib import Path


def patch(source):
    def replace_once(old, new):
        nonlocal source
        if source.count(old) != 1:
            raise SystemExit(f"srvpro patch expected one occurrence: {old}")
        source = source.replace(old, new, 1)

    anchor = "  CLIENT_set_ip = global.CLIENT_set_ip = function(client, xff_ip) {"
    replace_once(anchor, """  // A stream proxy without address forwarding represents multiple clients.
  function sharedProxyAddress(client) {
    return client.ip === toIpv6(client.physical_ip) && isTrustedProxy(client.physical_ip);
  }

  function badIPLimitReached(client) {
    return !sharedProxyAddress(client) && ROOM_bad_ip[client.ip] > 5;
  }

""" + anchor)
    replace_once("if (ROOM_bad_ip[client.ip] > 5 || ROOM_connected_ip[client.ip] > 10)",
                 "if (badIPLimitReached(client) || ROOM_connected_ip[client.ip] > 10)")
    old = r'(?m)^( +)if \(handle_data\.feedback\.type === "OVERSIZE"(?: \|\| handle_data\.feedback\.type === "INVALID_PACKET")? \|\| ROOM_bad_ip\[client\.ip\] > 5\) \{\n\1  bad_ip_count = ROOM_bad_ip\[client\.ip\];\n\1  if \(bad_ip_count\) \{\n\1    ROOM_bad_ip\[client\.ip\] = bad_ip_count \+ 1;\n\1  \} else \{\n\1    ROOM_bad_ip\[client\.ip\] = 1;\n\1  \}'
    source, count = re.subn(old, lambda match: "\n".join(match[1] + line for line in (
        'if (handle_data.feedback.type === "OVERSIZE" || handle_data.feedback.type === "INVALID_PACKET" || badIPLimitReached(client)) {',
        '  if (!sharedProxyAddress(client)) {',
        '    ROOM_bad_ip[client.ip] = (ROOM_bad_ip[client.ip] || 0) + 1;',
        '  }',
    )), source)
    if count != 2:
        raise SystemExit(f"srvpro patch expected two bad packet handlers, found {count}")
    # Node TCP sockets have no name property before PLAYER_INFO.
    replace_once("} else if (client.name === null) {",
                 "} else if (client.name == null) {")
    replace_once("var bad_ip_count, buffer, ctos_filter", "var buffer, ctos_filter")
    return source


def patch_ctos_limit(source):
    old = "if (l === limit - 1) {"
    new = "if (l === limit - 1 && messageBuffer.length > 0) {"
    if source.count(old) != 1:
        raise SystemExit("srvpro patch expected one parser limit check")
    return source.replace(old, new, 1)


if __name__ == "__main__":
    server = Path(sys.argv[1])
    parser = server.with_name("YGOProMessages.js")
    old_parser = parser.read_text(encoding="utf-8")
    new_parser = patch_ctos_limit(old_parser)
    new_server = patch(server.read_text(encoding="utf-8"))
    parser.with_name("YGOProMessages.js.pre-ctos-limit.bak").write_bytes(parser.read_bytes())
    parser.write_text(new_parser, encoding="utf-8")
    server.write_text(new_server, encoding="utf-8")
