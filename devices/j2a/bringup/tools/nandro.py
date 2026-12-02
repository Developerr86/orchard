#!/usr/bin/env python3
"""Drive the read-only NAND probe (/dev/h2fmi-ro) over the Linux ACM shell and save its answers.
   tools/nandro.py /dev/cu.usbmodemXXXX OUTDIR 'gates' 'regs' 'params 0 0' 'read 0 0 0x7ff00 8224' ...
Text answers (gates, gates-on, regs, sdr-bringup) are printed; binary answers (params, feature, read)
are saved as OUTDIR/<command with spaces as _>.bin with the kernel's status line next to them.
Every command is one write to /dev/h2fmi-ro; the probe refuses program, erase and set-feature."""
import os, select, sys, termios, time, uuid

def open_port(path):
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    a = termios.tcgetattr(fd)
    a[0] = 0; a[1] = 0; a[3] = 0
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    a[4] = a[5] = termios.B115200
    a[6][termios.VMIN] = 0; a[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, a)
    return fd

def run(fd, shell_cmd, timeout=60):
    """Run one shell command; return (stdout text, rc)."""
    tag = uuid.uuid4().hex[:8]
    begin, end = f"__B_{tag}__", f"__E_{tag}__"
    os.write(fd, f"printf '__B_%s__\\n' {tag}; {shell_cmd}; printf '__E_%s__ %s\\n' {tag} $?\n".encode())
    buf, t_end = b"", time.time() + timeout
    while time.time() < t_end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: buf += os.read(fd, 1 << 16)
            except BlockingIOError: pass
            txt = buf.decode("utf-8", "replace").replace("\r", "")
            if end + " " in txt.split(begin + "\n", 1)[-1]:
                body = txt.split(begin + "\n", 1)[1]
                out, rest = body.split(end + " ", 1)
                return out, int(rest.split("\n", 1)[0].strip() or 1)
    raise TimeoutError(shell_cmd)

def main():
    port, outdir, cmds = sys.argv[1], sys.argv[2], sys.argv[3:]
    os.makedirs(outdir, exist_ok=True)
    fd = open_port(port)
    os.write(fd, b"\nstty -echo 2>/dev/null\n"); time.sleep(0.5)
    while select.select([fd], [], [], 0.2)[0]:
        try: os.read(fd, 1 << 16)
        except BlockingIOError: break
    for c in cmds:
        binary = c.split()[0] in ("params", "feature", "read")
        dump = "hexdump -v -e '32/1 \"%02x\" \"\\n\"' /dev/h2fmi-ro" if binary else "cat /dev/h2fmi-ro"
        out, rc = run(fd, f"echo '{c}' > /dev/h2fmi-ro && {dump}; r=$?; dmesg | tail -1 | grep h2fmi-ro >&2; exit_r=$r; (exit $exit_r)")
        lines = out.strip("\n").split("\n") if out.strip() else []
        if not binary:
            print(f"== {c}  (rc {rc})"); print("\n".join(lines)); continue
        lines = [l.rstrip() for l in lines]
        hexl = [l for l in lines if l and all(ch in "0123456789abcdef" for ch in l)]
        other = [l for l in lines if l not in hexl]
        data = bytes.fromhex("".join(hexl))
        name = os.path.join(outdir, c.replace(" ", "_") + ".bin")
        if rc == 0 and data:
            open(name, "wb").write(data)
        print(f"== {c}  (rc {rc}, {len(data)} bytes{' -> ' + name if rc == 0 and data else ''})")
        for l in other: print("   " + l)
    os.write(fd, b"stty echo 2>/dev/null\n")
    os.close(fd)

main()
