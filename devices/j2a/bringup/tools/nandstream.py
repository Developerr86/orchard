#!/usr/bin/env python3
"""Bulk read-only NAND dumps from the RAM-booted Linux over the USB network (CDC ECM), using the
probe driver's stream mode. The serial shell starts a producer piped into `nc -l`; the Mac
connects through the gadget's interface only (IP_BOUND_IF), never another network.

  tools/nandstream.py PORT OUT.bin heads              page 0 of every superblock 1..2031, first member lane
  tools/nandstream.py PORT OUT.bin pages L S FIRST N  N consecutive pages of lane L (S=1: SLC view)
  tools/nandstream.py PORT OUT.bin rows FILE          one "L S PAGE" per line
  tools/nandstream.py PORT OUT.bin tails              pages 254-255 of every lane of every superblock
  tools/nandstream.py PORT OUT.bin blocks B[,B...]     whole superblocks (8 lanes x 256 pages each)

Each record is 8228 bytes: [status, ret, lane, slc] + 8224 raw (2 x (1024 data, 16 OOB, 3072 data))."""
import os, re, select, socket, subprocess, sys, termios, time, uuid

REC = 4 + 8224
DEV_IP, PORTNUM = "169.254.77.2", 9000
HOST_MAC = "02:10:5a:31:00:01"          # g_cdc.host_addr on the kernel command line
IP_BOUND_IF = 25                         # macOS <netinet/in.h>


def open_port(path):
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    a = termios.tcgetattr(fd)
    a[0] = a[1] = a[3] = 0
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    a[4] = a[5] = termios.B115200
    a[6][termios.VMIN] = 0; a[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, a)
    return fd


def sh(fd, cmd, timeout=30):
    tag = uuid.uuid4().hex[:8]
    os.write(fd, f"{cmd}\nprintf '__E_%s__ %s\\n' {tag} $?\n".encode())   # marker on its own line
    buf, end = b"", time.time() + timeout
    while time.time() < end:
        if select.select([fd], [], [], 0.2)[0]:
            try: buf += os.read(fd, 65536)
            except BlockingIOError: pass
            m = re.search(rb"__E_" + tag.encode() + rb"__ (\d+)", buf)
            if m:
                return buf.decode("utf-8", "replace"), int(m.group(1))
    raise TimeoutError(cmd)


def mac_iface():
    out = subprocess.run(["ifconfig"], capture_output=True, text=True).stdout
    for block in re.split(r"\n(?=\S)", out):
        if HOST_MAC in block:
            name = block.split(":", 1)[0]
            ip = re.search(r"inet (169\.254\.\d+\.\d+)", block)
            return name, ip.group(1) if ip else None
    return None, None


def producer(mode, args):
    if mode == "heads":
        # first member lane of block 2031 is lane 3 (lanes 0-2 lack it); every other block has lane 0
        return ("b=1\nwhile [ $b -le 2031 ]; do\n  l=0; [ $b -eq 2031 ] && l=3\n"
                "  echo \"stream $l 0 $((b*256)) 1\" > /dev/h2fmi-ro; cat /dev/h2fmi-ro; b=$((b+1))\ndone"), 2031
    if mode == "pages":
        lane, slc, first, n = map(int, args)
        return f"echo 'stream {lane} {slc} {first} {n}' > /dev/h2fmi-ro; cat /dev/h2fmi-ro", n
    if mode == "blocks":
        # whole superblocks: lanes 0-7, pages 0-255 of each block named (comma-separated), lane-major
        blocks = [int(b) for b in args[0].split(",")]
        return ("for b in " + " ".join(map(str, blocks)) + "; do\n  l=0\n  while [ $l -le 7 ]; do\n"
                "    echo \"stream $l 0 $((b*256)) 256\" > /dev/h2fmi-ro; cat /dev/h2fmi-ro; l=$((l+1))\n"
                "  done\ndone"), len(blocks) * 8 * 256
    if mode == "slcblocks":
        # SLC view: lanes 0-7, pages 0-127 of each block named, lane-major (the VFL area)
        blocks = [int(b) for b in args[0].split(",")]
        return ("for b in " + " ".join(map(str, blocks)) + "; do\n  l=0\n  while [ $l -le 7 ]; do\n"
                "    echo \"stream $l 1 $((b*128)) 128\" > /dev/h2fmi-ro; cat /dev/h2fmi-ro; l=$((l+1))\n"
                "  done\ndone"), len(blocks) * 8 * 128
    if mode == "tails":
        # the last two pages (254, 255) of every lane of every superblock 1..2031: summaries/footers
        return ("b=1\nwhile [ $b -le 2031 ]; do\n  l=0\n  while [ $l -le 7 ]; do\n"
                "    echo \"stream $l 0 $((b*256+254)) 2\" > /dev/h2fmi-ro; cat /dev/h2fmi-ro; l=$((l+1))\n"
                "  done\n  b=$((b+1))\ndone"), 2031 * 8 * 2
    if mode == "rows":
        rows = [l.split() for l in open(args[0]) if l.strip()]
        body = "\n".join(f"echo 'stream {l} {s} {p} 1' > /dev/h2fmi-ro; cat /dev/h2fmi-ro" for l, s, p in rows)
        return body, len(rows)
    raise SystemExit(__doc__)


def main():
    port, out, mode, args = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
    prod, nrec = producer(mode, args)
    fd = open_port(port)
    os.write(fd, b"\x03\nstty -echo 2>/dev/null\n"); time.sleep(0.5)
    while select.select([fd], [], [], 0.3)[0]:
        try: os.read(fd, 65536)
        except BlockingIOError: break
    sh(fd, f"ip addr add {DEV_IP}/16 dev usb0 2>/dev/null; ip link set usb0 up")
    name, ip = None, None
    for _ in range(90):                   # macOS self-assigns 169.254/16 after DHCP gives up
        name, ip = mac_iface()
        if ip: break
        time.sleep(1)
    if not ip:
        raise SystemExit(f"no 169.254 address on the gadget interface ({name}); not sending anything")
    # The producer goes to a script file: no shell parsing surprises on the command line.
    sh(fd, "cat > /tmp/prod.sh <<'EOF'\n" + prod + "\nEOF\ntrue", timeout=120)   # terminator alone on its line
    sh(fd, f"pkill -f 'nc -l -p {PORTNUM}' 2>/dev/null; (sh /tmp/prod.sh | nc -l -p {PORTNUM}) >/dev/null 2>&1 &")
    time.sleep(1)
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.IPPROTO_IP, IP_BOUND_IF, socket.if_nametoindex(name))
    s.settimeout(30)
    s.connect((DEV_IP, PORTNUM))
    want, got, t0 = nrec * REC, 0, time.time()
    with open(out, "wb") as f:
        while got < want:
            chunk = s.recv(1 << 20)
            if not chunk: break
            f.write(chunk); got += len(chunk)
    s.close()
    dt = time.time() - t0
    print(f"{out}: {got}/{want} bytes, {got // REC} records, {got / dt / 1e6:.2f} MB/s via {name} ({ip})")
    sh(fd, f"pkill -f 'nc -l -p {PORTNUM}' 2>/dev/null; true")
    os.write(fd, b"stty echo 2>/dev/null\n")
    if got != want:
        raise SystemExit("short dump")


main()
