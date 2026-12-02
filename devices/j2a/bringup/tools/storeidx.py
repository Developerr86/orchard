#!/usr/bin/env python3
"""Index every dumped NAND page for the SFTL harness: one line per page,
   "lane slc block page status file offset hdr" (hdr 1: an 8228-byte stream record, 0: a bare 8224-byte page).
   tools/storeidx.py nand > sftl-port/store.idx"""
import os, re, sys
root = os.path.abspath(sys.argv[1])
REC = 8228
out = []
def add(lane, slc, blk, page, st, f, off, hdr):
    out.append(f"{lane} {slc} {blk} {page} {st} {f} {off} {hdr}")
# session 1: bare SLC pages from the probe (status unknown: 0x40 unless the page is blank)
s1 = os.path.join(root, "session1", "vfl-area")
for lane in range(8):
    for blk in (2040, 2041):
        d = os.path.join(s1, f"lane{lane}", f"blk{blk}")
        for fn in os.listdir(d):
            row = int(re.match(r"read_\d_\d_(0x[0-9a-f]+)_8224\.bin", fn).group(1), 16)
            raw = open(os.path.join(d, fn), "rb").read()
            st = 0x49 if raw == b"\xff" * len(raw) else 0x40
            add(lane, 1, blk, row & 0xff, st, os.path.join(d, fn), 0, 0)
def recs(path):
    with open(path, "rb") as f:
        i = 0
        while True:
            h = f.read(4)
            if len(h) < 4: return
            f.seek(8224, 1)
            yield i, h[0], h[2], h[3]
            i += 1
s2 = os.path.join(root, "session2")
for i, st, lane, slc in recs(os.path.join(s2, "heads.bin")):
    add(lane, slc, i + 1, 0, st, os.path.join(s2, "heads.bin"), i * REC, 1)
for i, st, lane, slc in recs(os.path.join(s2, "tails.bin")):
    add(lane, slc, 1 + i // 16, 254 + i % 2, st, os.path.join(s2, "tails.bin"), i * REC, 1)
for fn in sorted(os.listdir(os.path.join(s2, "blocks"))):
    m = re.match(r"b(\d+)_l(\d)\.bin", fn)
    blk = int(m.group(1))
    for i, st, lane, slc in recs(os.path.join(s2, "blocks", fn)):
        add(lane, slc, blk, i, st, os.path.join(s2, "blocks", fn), i * REC, 1)
for extra in sorted(os.listdir(os.path.join(s2))):
    if extra.startswith("fetch-") and extra.endswith(".bin"):       # harness follow-ups: rows files
        rows = [l.split() for l in open(os.path.join(s2, extra[:-4] + ".rows"))]
        for (i, st, lane, slc), (l, s, pg) in zip(recs(os.path.join(s2, extra)), rows):
            pg = int(pg); npages = 128 if int(s) else 256
            add(lane, slc, pg // npages, pg % npages, st, os.path.join(s2, extra), i * REC, 1)
print("\n".join(out))
print(f"{len(out)} pages", file=sys.stderr)
