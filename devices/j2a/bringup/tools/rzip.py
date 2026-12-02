#!/usr/bin/env python3
"""Extract named members from a remote zip (IPSW) with HTTP range requests.
usage: rzip.py URL OUTDIR MEMBER [MEMBER...]"""
import os, struct, sys, urllib.request, zlib, hashlib

UA = {'User-Agent': 'Mozilla/5.0'}


def get(url, start, end):
    req = urllib.request.Request(url, headers={**UA, 'Range': f'bytes={start}-{end}'})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def size(url):
    req = urllib.request.Request(url, method='HEAD', headers=UA)
    with urllib.request.urlopen(req, timeout=60) as r:
        return int(r.headers['Content-Length'])


def central_directory(url):
    total = size(url)
    tail = get(url, max(0, total - 65557), total - 1)
    i = tail.rfind(b'PK\x05\x06')
    _, _, _, _, count, cd_size, cd_off, _ = struct.unpack_from('<IHHHHIIH', tail, i)
    if cd_off == 0xFFFFFFFF or count == 0xFFFF:  # zip64
        j = tail.rfind(b'PK\x06\x07')
        z64_off = struct.unpack_from('<Q', tail, j + 8)[0]
        z64 = get(url, z64_off, z64_off + 55)
        count, cd_size, cd_off = struct.unpack_from('<QQQ', z64, 32)
    cd = get(url, cd_off, cd_off + cd_size - 1)
    entries, p = {}, 0
    while p < len(cd) and cd[p:p + 4] == b'PK\x01\x02':
        method = struct.unpack_from('<H', cd, p + 10)[0]
        csize, usize = struct.unpack_from('<II', cd, p + 20)
        nlen, xlen, clen = struct.unpack_from('<HHH', cd, p + 28)
        off = struct.unpack_from('<I', cd, p + 42)[0]
        name = cd[p + 46:p + 46 + nlen].decode()
        extra = cd[p + 46 + nlen:p + 46 + nlen + xlen]
        q = 0
        while q + 4 <= len(extra):  # zip64 extended info
            hid, hlen = struct.unpack_from('<HH', extra, q)
            if hid == 1:
                vals = list(struct.unpack_from('<' + 'Q' * (hlen // 8), extra, q + 4))
                if usize == 0xFFFFFFFF: usize = vals.pop(0)
                if csize == 0xFFFFFFFF: csize = vals.pop(0)
                if off == 0xFFFFFFFF: off = vals.pop(0)
            q += 4 + hlen
        entries[name] = (method, csize, usize, off)
        p += 46 + nlen + xlen + clen
    return entries


def extract(url, entry):
    method, csize, usize, off = entry
    hdr = get(url, off, off + 29)
    nlen, xlen = struct.unpack_from('<HH', hdr, 26)
    start = off + 30 + nlen + xlen
    data = get(url, start, start + csize - 1)
    if method == 8:
        data = zlib.decompress(data, -15)
    assert len(data) == usize, (len(data), usize)
    return data


if __name__ == '__main__':
    url, out, members = sys.argv[1], sys.argv[2], sys.argv[3:]
    os.makedirs(out, exist_ok=True)
    cd = central_directory(url)
    for m in members:
        if m not in cd:
            print('MISSING', m); continue
        data = extract(url, cd[m])
        path = os.path.join(out, os.path.basename(m))
        open(path, 'wb').write(data)
        print(hashlib.sha256(data).hexdigest(), len(data), m)
