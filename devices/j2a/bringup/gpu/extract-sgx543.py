#!/usr/bin/env python3
"""sgx543.fw from a decrypted 32-bit iOS kernelcache, the layout apple-sgx loads (apple_sgx_hw.c struct sgx_fw_header):
"SGX543FW", version 1, then IMGSGX543's __DATA,__data and __TEXT,__const with their offsets, sizes and VM addresses,
and the build. Orchard's recipe step sgx543-from-kernelcache@1 (12H321) pins the result's sha256.

    extract-sgx543.py KERNELCACHE.macho BUILD OUT [--expect SHA256]
"""
import hashlib
import re
import struct
import sys

LC_SEGMENT = 0x1


def segments(m, base=0):
    magic, cpu, sub, ftype, ncmds, sizeofcmds, flags = struct.unpack_from("<7I", m, base)
    assert magic == 0xFEEDFACE, hex(magic)
    p = base + 28
    out = []
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<2I", m, p)
        if cmd == LC_SEGMENT:
            name = m[p + 8:p + 24].split(b"\0")[0].decode()
            vmaddr, vmsize, fileoff, filesize, maxp, initp, nsects, sflags = struct.unpack_from("<8I", m, p + 24)
            sects = []
            q = p + 56
            for _ in range(nsects):
                sname = m[q:q + 16].split(b"\0")[0].decode()
                segn = m[q + 16:q + 32].split(b"\0")[0].decode()
                addr, ssize, off = struct.unpack_from("<3I", m, q + 32)
                sects.append((segn, sname, addr, ssize, off))
                q += 68
            out.append((name, vmaddr, vmsize, fileoff, filesize, sects))
        p += size
    return out


def main():
    kc, build, out = sys.argv[1], sys.argv[2], sys.argv[3]
    expect = sys.argv[sys.argv.index("--expect") + 1] if "--expect" in sys.argv else None
    m = open(kc, "rb").read()
    segs = segments(m)

    def va2off(va):
        for name, vmaddr, vmsize, fileoff, filesize, _ in segs:
            if vmaddr <= va < vmaddr + filesize:
                return fileoff + va - vmaddr
        raise ValueError(hex(va))

    info = [s for s in segs if s[0] == "__PRELINK_INFO"][0]
    plist = m[info[3]:info[3] + info[4]].decode("utf-8", "replace")
    # The kext's dict: its bundle id, then its _PrelinkExecutableLoadAddr.
    i = plist.find("IMGSGX543")
    assert i > 0, "no IMGSGX543 in __PRELINK_INFO"
    start = plist.rfind("<dict>", 0, i)
    m2 = re.search(r"<key>_PrelinkExecutableLoadAddr</key>\s*<integer[^>]*>(0x[0-9a-fA-F]+|\d+)</integer>",
                   plist[start:start + 20000])
    assert m2, "no load address"
    load = int(m2.group(1), 0)
    bid = re.search(r"<key>CFBundleIdentifier</key>\s*<string>([^<]+)</string>", plist[start:start + 20000]).group(1)
    kext = segments(m, va2off(load))
    sect = {(s[0], s[1]): s for seg in kext for s in seg[5]}
    data, const = sect[("__DATA", "__data")], sect[("__TEXT", "__const")]
    print(f"{bid} at {load:#x}: __data {data[2]:#x} +{data[3]:#x}, __const {const[2]:#x} +{const[3]:#x}")
    dbytes = m[va2off(data[2]):va2off(data[2]) + data[3]]
    cbytes = m[va2off(const[2]):va2off(const[2]) + const[3]]
    for layout in ("data-const", "const-data"):
        hdr_size = 64
        if layout == "data-const":
            doff, coff = hdr_size, hdr_size + len(dbytes)
            body = dbytes + cbytes
        else:
            coff, doff = hdr_size, hdr_size + len(cbytes)
            body = cbytes + dbytes
        hdr = b"SGX543FW" + struct.pack("<7I", 1, doff, len(dbytes), coff, len(cbytes), data[2], const[2])
        hdr += build.encode().ljust(16, b"\0")
        hdr = hdr.ljust(hdr_size, b"\0")
        fw = hdr + body
        h = hashlib.sha256(fw).hexdigest()
        print(f"  {layout}: {len(fw)} bytes, sha256 {h}{'  <- matches' if expect and h == expect else ''}")
        if not expect or h == expect:
            open(out, "wb").write(fw)
            print("  written", out)
            return 0
    print("no layout matched the expected sha256")
    return 1


if __name__ == "__main__":
    sys.exit(main())
