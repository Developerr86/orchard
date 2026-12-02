#!/usr/bin/env python3
"""Records from tools/nandstream.py: [status, ret, lane, slc] + 8224 raw bytes.
Import: records(path) yields (status, ret, lane, slc, data8192, oob32)."""
import struct, sys

REC = 4 + 8224


def split(raw):
    data = b"".join(raw[c * 4112:c * 4112 + 1024] + raw[c * 4112 + 1040:(c + 1) * 4112] for c in range(2))
    oob = b"".join(raw[c * 4112 + 1024:c * 4112 + 1040] for c in range(2))
    return data, oob


def records(path):
    with open(path, "rb") as f:
        while True:
            r = f.read(REC)
            if len(r) < REC:
                return
            st, ret, lane, slc = r[0], struct.unpack("b", r[1:2])[0], r[2], r[3]
            data, oob = split(r[4:])
            yield st, ret, lane, slc, data, oob


if __name__ == "__main__":
    import collections
    c = collections.Counter((st, ret) for st, ret, *_ in records(sys.argv[1]))
    print({f"st {st:#x} ret {ret}": n for (st, ret), n in sorted(c.items())})
