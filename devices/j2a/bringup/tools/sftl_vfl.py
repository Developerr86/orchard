#!/usr/bin/env python3
"""Offline VFL parse of the iPad3,3 NAND dumps, following Orchard's apple-sftl-core.c sftl_vfl()
(members -> index -> checkpoint -> per-lane tables), adapted to 8 KiB pages (2 chunks, 32 OOB bytes).
   tools/sftl_vfl.py nand/session1/vfl-area
Lane mapping (measured): lane = bus + 2*(2*ce + cau)."""
import collections, os, struct, sys

ROOT = sys.argv[1]
BLOCKS, VFL_PAGES, LANES = 2048, 128, 8
CHUNK_LO, CHUNK_META, CHUNK_RAW, CHUNKS = 1024, 16, 4112, 2


def lane_addr(lane):
    bus, idx = lane & 1, lane >> 1
    return bus, idx >> 1, idx & 1          # bus, ce, cau


def page(lane, blk, p):
    bus, ce, cau = lane_addr(lane)
    row = cau << 19 | blk << 8 | 1 << 22 | p
    f = os.path.join(ROOT, f"lane{lane}", f"blk{blk}", f"read_{bus}_{ce}_{row:#x}_8224.bin")
    raw = open(f, "rb").read()
    data = b"".join(raw[c * CHUNK_RAW:c * CHUNK_RAW + CHUNK_LO] +
                    raw[c * CHUNK_RAW + CHUNK_LO + CHUNK_META:(c + 1) * CHUNK_RAW] for c in range(CHUNKS))
    oob = b"".join(raw[c * CHUNK_RAW + CHUNK_LO:c * CHUNK_RAW + CHUNK_LO + CHUNK_META] for c in range(CHUNKS))
    return data, oob


def erased(b):
    return b == b"\xff" * len(b)


# 1. members from the bootstrap (lane 0, block 2041, SLC page 0)
data, oob = page(0, 2041, 0)
assert oob[:4] == bytes.fromhex("20ffff00"), oob[:8].hex()
members = []
for i in range(8):
    blk, lane, pad = struct.unpack_from("<HBB", data, 0x100 + 4 * i)
    assert pad == 0
    members.append((blk, lane))
print("members:", members)

# 2. index: each (group, page) is 4 identical copies
slots = {}
for g in range(2):
    for p in range(VFL_PAGES):
        copies, sample = 0, None
        for c in range(4):
            blk, lane = members[g * 4 + c]
            d, o = page(lane, blk, p)
            if erased(o):
                assert erased(d), f"g{g} p{p} c{c}: erased OOB, data not"
                continue
            if sample is None:
                assert o[0] == 0x20 and o[3] == 0, (g, p, o[:8].hex())
                sample = (d, o)
            else:
                assert (d, o) == sample, f"g{g} p{p} copy {c} differs"
            copies |= 1 << c
        if copies:
            d, o = sample
            tag, age = o[1], struct.unpack_from("<I", o, 4)[0]
            slots[g, p] = dict(copies=copies, tag=tag, age=age, data=d, oob=o)

for g in range(2):
    ps = [p for p in range(VFL_PAGES) if (g, p) in slots]
    a0 = slots[g, 0]["age"]
    bad_age = [p for p in ps if slots[g, p]["age"] + p != a0]
    tags = collections.Counter("hdr" if slots[g, p]["tag"] == 0xff else slots[g, p]["tag"] for p in ps)
    print(f"group {g}: {len(ps)} pages, copies {set(slots[g, p]['copies'] for p in ps)}, "
          f"age[0] {a0:#x}, age chain breaks {bad_age}, tags {dict(tags)}")

# 3. checkpoint = header with the smallest age (ages count down)
hdrs = [(s["age"], g, p) for (g, p), s in slots.items() if s["tag"] == 0xff and s["copies"] == 0xf]
age, g, p = min(hdrs)
h = slots[g, p]["data"]
print(f"checkpoint: group {g} page {p} age {age:#x}")
print("header +0..0x20:", h[:0x20].hex(" "))
v10, ftl_sub, vfl_sub = struct.unpack_from("<HHH", h, 10)
print(f"  +10 = {v10} (Orchard expects 16)   +12 FTLSuBlks = {ftl_sub}   +14 VFLSuBlks = {vfl_sub}")
for off in range(0x10, 0x200, 4):
    w = struct.unpack_from("<I", h, off)[0]
    if w not in (0, 0xffffffff):
        print(f"  +{off:#05x}: {w:#010x}")

# 4. per-lane tables
refs = [struct.unpack_from("<H", h, 0x200 + 32 * lane)[0] for lane in range(LANES)]
print("refs:", [f"g{r >> 15}p{r & 0x7fff}" for r in refs])
for lane, r in enumerate(refs):
    t = slots[r >> 15, r & 0x7fff]
    assert t["tag"] == lane and t["copies"] == 0xf and t["age"] > age, (lane, t["tag"], hex(t["age"]))
    vals = struct.unpack_from(f"<{BLOCKS}H", t["data"], 0)
    off = [b for b, v in enumerate(vals) if v & 0x8000]
    flagged = [(b, hex(v)) for b, v in enumerate(vals) if not v & 0x8000 and v]
    print(f"lane {lane}: {len(off)} blocks not in lane: {off[:20]}{' ...' if len(off) > 20 else ''}; "
          f"flags {flagged[:6]}{' ...' if len(flagged) > 6 else ''}")
    rest = t["data"][2 * BLOCKS:]
    nz = [i for i in range(0, len(rest), 2) if rest[i:i + 2] not in (b"\0\0", b"\xff\xff")]
    if nz:
        print(f"   bytes after the block table: first non-blank at +{2 * BLOCKS + nz[0]:#x}")

# Also: the older (first) header for comparison
for (g2, p2), s in sorted(slots.items()):
    if s["tag"] == 0xff:
        print(f"first header g{g2}p{p2} age {s['age']:#x}: +10/+12/+14 = {struct.unpack_from('<HHH', s['data'], 10)}")
        break
