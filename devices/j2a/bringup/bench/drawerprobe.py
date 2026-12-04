#!/usr/bin/python3
"""Open and close Omarchy's app drawer over IPC and record, every 100 ms: screen updates (simpledrm_copy commits),
when the IPC call returned, the copy time, and the shell's busiest threads (CPU ticks)."""
import glob
import os
import subprocess
import time

F = sorted(glob.glob("/sys/kernel/debug/dri/*/simpledrm_copy"))[0]


def kv():
    d = {}
    for line in open(F):
        k, _, v = line.partition(" ")
        v = v.strip()
        d[k] = int(v) if v.isdigit() else v
    return d


Q = int(subprocess.check_output(["pgrep", "-f", "^qs -p /usr/share/omarchy/shell/shell.qml"]).split()[0])


def threads():
    out = {}
    for t in os.listdir(f"/proc/{Q}/task"):
        try:
            s = open(f"/proc/{Q}/task/{t}/stat").read()
            r = s.rfind(")")
            f = s[r + 2:].split()
            out[s[s.find("(") + 1:r] + ":" + t] = int(f[11]) + int(f[12])
        except OSError:
            pass
    return out


def call(fn):
    return subprocess.Popen(["runuser", "-u", "tablet", "--", "env", "XDG_RUNTIME_DIR=/run/user/1000",
                             "OMARCHY_PATH=/usr/share/omarchy", "OMARCHY_SHELL_IPC_TIMEOUT=30s",
                             "/usr/share/omarchy/bin/omarchy-shell", "omarchy.dock", fn])


for label, fn in (("open #1", "openApps"), ("close #1", "closeApps"), ("open #2", "openApps"), ("close #2", "closeApps")):
    k0, t0, th0 = kv(), time.time(), threads()
    p = call(fn)
    frames, done, last = [], None, k0["commits"]
    while time.time() - t0 < 8:
        time.sleep(0.1)
        c = kv()["commits"]
        if c != last:
            frames.append(round(time.time() - t0, 1))
            last = c
        if done is None and p.poll() is not None:
            done = round(time.time() - t0, 2)
    k1, th1 = kv(), threads()
    busy = sorted(((th1[k] - th0.get(k, 0), k) for k in th1 if th1[k] - th0.get(k, 0) > 0), reverse=True)[:4]
    print(f"{label}: ipc returned {done}s; {k1['commits'] - k0['commits']} screen updates at {frames}; "
          f"copy {(k1['ns'] - k0['ns']) / 1e6:.0f} ms; qs threads (ticks): {busy}")
