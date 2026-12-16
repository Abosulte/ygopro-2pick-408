"""Check YRP2 draft reconstruction independently from the clients and server."""
import hashlib
import lzma
from pathlib import Path
import struct
import sys


seeds = set()


def parse(path):
    raw = path.read_bytes()
    assert raw[:4] == b"yrp2" and raw[8] & 1
    seed = raw[32:64]
    assert len(seed) == 32 and seed[20:22] == b"\x01\x02"
    assert seed[22:] == hashlib.sha256(b"Abosulte/ygopro-408/room-rules" + seed[:22]).digest()[:10]
    assert seed not in seeds, "reused draft seed"
    seeds.add(seed)
    packed = raw[24:29] + raw[16:20] + bytes(4) + raw[80:]
    if sys.argv[2:] == ["--legacy-eopm"]:
        # Only for the separately built legacy control. The release must always pass
        # the known-size check without falling back to another decoding strategy.
        try:
            lzma.LZMADecompressor(format=lzma.FORMAT_ALONE).decompress(packed, max_length=524289)
        except lzma.LZMAError:
            print(f"{path.name}: size-aware reader rejected the legacy stream")
        packed = raw[24:29] + b"\xff" * 8 + raw[80:]
    decoder = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE)
    body = decoder.decompress(packed, max_length=524289)
    assert decoder.eof and not decoder.unused_data
    assert len(body) == int.from_bytes(raw[16:20], "little") <= 524288
    names = [body[i:i+40].decode("utf-16-le").rstrip("\0") for i in (0, 40)]
    assert struct.unpack_from("<4I", body, 80) == (8000, 5, 1, 0x50000)
    decks = {}
    pos = 96
    for name in names:
        cards = []
        for minimum, maximum in ((28, 47), (8, 15)):
            count, = struct.unpack_from("<I", body, pos)
            pos += 4
            assert minimum <= count <= maximum
            cards.append(sorted(struct.unpack_from(f"<{count}I", body, pos)))
            pos += count * 4
        decks[name] = cards
    assert len(decks) == 2
    # Only live duel responses should remain, never the selection of draft candidates.
    assert body[pos:pos+5] == bytes.fromhex("0407000000")
    while pos < len(body):
        length = body[pos]
        assert 1 <= length <= 64
        pos += length + 1
    assert pos == len(body)
    return names, decks


root = Path(sys.argv[1])
names, decks = parse(root / "1.yrp")
assert parse(root / "2.yrp") == (names[::-1], decks)
assert parse(root / "3.yrp") == (names, decks)
print("YRP2 options, seats, main/extra decks and response framing passed")
