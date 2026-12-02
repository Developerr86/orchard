#!/usr/bin/env python3
"""Run shell commands on the RAM-booted Linux over its CDC ACM port and print the output.
   tools/ser.py /dev/cu.usbmodemXXXX 'cmd1' ['cmd2' ...]     (each command waits for an end marker)
   env SER_TIMEOUT=seconds per command (default 20)."""
import os, sys, termios, time, select, uuid

def open_port(path):
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    a = termios.tcgetattr(fd)
    a[0] = 0; a[1] = 0; a[3] = 0                      # raw iflag, oflag, lflag
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    a[4] = a[5] = termios.B115200
    a[6][termios.VMIN] = 0; a[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, a)
    return fd

def read_until(fd, marker, timeout):
    buf = b""; end = time.time() + timeout
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: buf += os.read(fd, 65536)
            except BlockingIOError: pass
            if marker and marker in buf: return buf, True
    return buf, False

def main():
    port, cmds = sys.argv[1], sys.argv[2:]
    tmo = float(os.environ.get("SER_TIMEOUT", "20"))
    fd = open_port(port)
    os.write(fd, b"\n"); read_until(fd, None, 1.0)           # drain banner / prompt
    for c in cmds:
        tag = uuid.uuid4().hex[:8]
        m = f"__END_{tag}__".encode()
        os.write(fd, f"{c}; printf '__END_%s__ rc=%s\\n' {tag} $?\n".encode())
        out, ok = read_until(fd, m + b" rc=", tmo)
        out2, _ = read_until(fd, b"\n", 1.0); out += out2
        text = out.decode("utf-8", "replace").replace("\r", "")
        lines = text.split("\n")
        # drop the echoed command line(s) and the prompt noise
        body = [l for l in lines if "__END_%s__" not in l and not l.startswith("~ # ")]
        sys.stdout.write("$ " + c + "\n" + "\n".join(body).rstrip() + ("\n" if ok else "\n[timeout]\n"))
        sys.stdout.flush()
    os.close(fd)

main()
