#!/usr/bin/env python3
"""Index ONE session's dumps (no mixing with older sessions) for the SFTL harness.
   tools/storeidx3.py nand/session3 > sftl-port/store.idx
Files: vfl-2040-2041.bin (slcblocks 2040,2041), heads.bin, tails.bin, blocks/b<B>.bin (blocks mode, lane-major),
fetch-N.bin + fetch-N.rows (rows mode)."""
import os, re, sys
root = os.path.abspath(sys.argv[1]); REC = 8228; out = []
def recs(path):
    with open(path, "rb") as f:
        i = 0
        while True:
            h = f.read(4)
            if len(h) < 4: return
            f.seek(8224, 1); yield i, h[0], h[2], h[3]; i += 1
def add(l, s, b, p, st, f, i): out.append(f"{l} {s} {b} {p} {st} {f} {i * REC} 1")
f = os.path.join(root, "vfl-2040-2041.bin")
for i, st, lane, slc in recs(f):
    add(lane, 1, (2040, 2041)[i // 1024], i % 128, st, f, i)
f = os.path.join(root, "heads.bin")
for i, st, lane, slc in recs(f): add(lane, 0, i + 1, 0, st, f, i)
f = os.path.join(root, "tails.bin")
for i, st, lane, slc in recs(f): add(lane, 0, 1 + i // 16, 254 + i % 2, st, f, i)
bd = os.path.join(root, "blocks")
for fn in sorted(os.listdir(bd)) if os.path.isdir(bd) else []:
    m = re.fullmatch(r"b(\d+)\.bin", fn)
    if not m: continue
    f = os.path.join(bd, fn)
    for i, st, lane, slc in recs(f): add(lane, 0, int(m.group(1)), i % 256, st, f, i)
for fn in sorted(os.listdir(root)):
    m = re.fullmatch(r"fetch-(\d+)\.bin", fn)
    if not m: continue
    rows = [l.split() for l in open(os.path.join(root, f"fetch-{m.group(1)}.rows"))]
    f = os.path.join(root, fn)
    for (i, st, lane, slc), (l, s, pg) in zip(recs(f), rows):
        n = 128 if int(s) else 256; add(lane, slc, int(pg) // n, int(pg) % n, st, f, i)
print("\n".join(out)); print(f"{len(out)} pages", file=sys.stderr)
