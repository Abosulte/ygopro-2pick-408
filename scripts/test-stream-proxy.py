"""Exercise two YGOPro protocol clients through the same nginx stream proxy."""
import socket
import struct
import sys
import time

address = (sys.argv[1], 14083)


def packet(protocol, payload):
    return struct.pack("<HB", len(payload) + 1, protocol) + payload


def text_field(value):
    return value.encode("utf-16-le").ljust(40, b"\0")


def read_exact(client, size):
    data = b""
    while len(data) < size:
        fragment = client.recv(size - len(data))
        if not fragment:
            raise EOFError("server closed before completing the response")
        data += fragment
    return data


def expect_join(client):
    for _ in range(32):
        length, = struct.unpack("<H", read_exact(client, 2))
        response = read_exact(client, length)
        if response[0] == 0x12:  # STOC_JOIN_GAME
            return
        if response[0] == 0x02:  # STOC_ERROR_MSG
            raise AssertionError(f"server refused the normal client: {response.hex()}")
    raise AssertionError("normal client did not receive STOC_JOIN_GAME")


# Normal client B connects first and remains connected while A is rejected.
with socket.create_connection(address, timeout=6) as player:
    # Separate connections from A make the old shared score cross the limit.
    for _ in range(7):
        with socket.create_connection(address, timeout=6) as rejected:
            # CHAT is valid in an established room, but disallowed before PLAYER_INFO.
            rejected.settimeout(1.5)
            rejected.sendall(packet(0x16, "hello\0".encode("utf-16-le")))
            try:
                assert rejected.recv(1) == b"", "pre-connect CHAT was accepted"
            except ConnectionResetError:
                pass

    identify = packet(0x17, bytes(4)) + packet(0x10, text_field("ProxyPlayerB"))
    join = identify + packet(0x12, struct.pack("<H2xI", 4962, 0) + text_field("M#proxytest"))
    for split in (join[:1], join[1:10], join[10:-2], join[-2:]):
        player.sendall(split)
        time.sleep(.025)
    expect_join(player)

# A fresh connection from B must also be accepted after the old limit was exceeded.
with socket.create_connection(address, timeout=6) as player:
    # Use a fresh room so teardown of the first room cannot affect the test.
    player.sendall(identify + packet(0x12, struct.pack("<H2xI", 4962, 0) + text_field("M#proxyfresh")))
    expect_join(player)

print("TCP proxy: all seven invalid requests were closed, and player B joined twice")
