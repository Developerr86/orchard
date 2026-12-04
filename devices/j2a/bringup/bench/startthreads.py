import os, subprocess, time
import sys
subprocess.run(["python3", "/root/qsrestart.py", "QT_LOGGING_RULES="] + sys.argv[1:], stdout=subprocess.DEVNULL)
time.sleep(0.5)
Q = int(subprocess.check_output(["pgrep", "-f", "^qs -p /usr/share/omarchy/shell/shell.qml"]).split()[0])
E = ["runuser", "-u", "tablet", "--", "env", "XDG_RUNTIME_DIR=/run/user/1000", "OMARCHY_PATH=/usr/share/omarchy", "WAYLAND_DISPLAY=wayland-0", "OMARCHY_SHELL_IPC_TIMEOUT=2s", "/usr/share/omarchy/bin/omarchy-shell", "shell", "ping"]
t0 = time.time(); up = None; hist = []
def threads():
    out = {}
    for t in os.listdir(f"/proc/{Q}/task"):
        try:
            s = open(f"/proc/{Q}/task/{t}/stat").read(); r = s.rfind(")"); f = s[r + 2:].split()
            out[s[s.find("(") + 1:r] + ":" + t] = int(f[11]) + int(f[12])
        except OSError: pass
    return out
while time.time() - t0 < 40:
    hist.append((round(time.time() - t0, 1), threads()))
    if up is None and subprocess.run(E, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        up = round(time.time() - t0, 1)
    time.sleep(1)
print("ipc up at", up)
last = hist[-1][1]
print("top threads:", sorted(((v, k) for k, v in last.items()), reverse=True)[:8])
prev = {}
for t, th in hist[::3]:
    tot = sum(th.values()); main = th.get(f"qs:{Q}", 0)
    print(f"  {t:5}s total {tot/100:.1f}s main {main/100:.1f}s")
