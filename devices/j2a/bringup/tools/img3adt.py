#!/usr/bin/env python3
"""IMG3 decrypt (AES-256-CBC via openssl) and Apple device tree dump.
usage: img3adt.py decrypt IN.img3 IV KEY OUT.bin
       img3adt.py adt IN.bin > dump.txt"""
import struct, subprocess, sys


def img3_tags(blob):
    magic, full, _, _, ident = struct.unpack_from('<4sIII4s', blob, 0)
    assert magic == b'3gmI', magic
    p, tags = 20, []
    while p + 12 <= len(blob):
        tmagic, total, dlen = struct.unpack_from('<4sII', blob, p)
        tags.append((tmagic[::-1].decode(), blob[p + 12:p + 12 + dlen]))
        p += total
    return ident[::-1].decode(), tags


def decrypt(path, iv, key, out):
    ident, tags = img3_tags(open(path, 'rb').read())
    data = dict(tags)['DATA']
    n = len(data) & ~15
    plain = subprocess.run(['openssl', 'enc', '-d', '-aes-256-cbc', '-nopad', '-K', key, '-iv', iv],
                           input=data[:n], capture_output=True, check=True).stdout
    open(out, 'wb').write(plain + data[n:])
    print(ident, len(data), 'bytes', 'head', plain[:16].hex())


def fmt(name, val):
    if len(val) == 0:
        return ''
    txt = val.rstrip(b'\0')
    if txt and all(32 <= c < 127 for c in txt) and (len(val) - len(txt)) <= 4 or \
            (b'\0' in txt and all(32 <= c < 127 or c == 0 for c in txt) and txt[:1].isalpha()):
        return repr(txt.decode('ascii', 'replace'))
    if len(val) <= 64:
        if len(val) % 4 == 0:
            return '<' + ' '.join('%#x' % w for w in struct.unpack('<%dI' % (len(val) // 4), val)) + '>'
        return val.hex()
    return '[%d bytes] %s...' % (len(val), val[:32].hex())


def node(blob, p, path, out):
    nprops, nchild = struct.unpack_from('<II', blob, p)
    p += 8
    props = []
    for _ in range(nprops):
        name = blob[p:p + 32].split(b'\0')[0].decode()
        length = struct.unpack_from('<I', blob, p + 32)[0]
        flag, length = length & 0x80000000, length & 0x7fffffff
        val = blob[p + 36:p + 36 + length]
        props.append((name, val, flag))
        p += 36 + ((length + 3) & ~3)
    me = dict((n, v) for n, v, _ in props).get('name', b'?').rstrip(b'\0').decode()
    here = '/' if path is None else path.rstrip('/') + '/' + me
    for n, v, f in props:
        out.append('%s : %s%s = %s' % (here, n, ' (placeholder)' if f else '', fmt(n, v)))
    for _ in range(nchild):
        p = node(blob, p, here, out)
    return p


if __name__ == '__main__':
    if sys.argv[1] == 'decrypt':
        decrypt(*sys.argv[2:6])
    else:
        out = []
        node(open(sys.argv[2], 'rb').read(), 0, None, out)
        print('\n'.join(out))
