#!/usr/bin/python3
"""Start Firefox as tablet on the session's display with a throwaway profile (/tmp/fxbench-<label>), optional
user.js from argv[2], sample all Firefox processes' CPU every second for 75 s, then stop it."""
import os, shutil, signal, subprocess, sys, time
label = sys.argv[1]; userjs = sys.argv[2] if len(sys.argv) > 2 else None
prof = f"/tmp/fxbench-{label}"
keep = os.environ.get("FX_KEEP") == "1"
if not keep:
    shutil.rmtree(prof, ignore_errors=True); os.makedirs(prof)
    if userjs: shutil.copy(userjs, prof + "/user.js")
os.system(f"chown -R 1000:1000 {prof}")
Q = int(subprocess.check_output(["pgrep", "-f", "^qs -p /usr/share/omarchy/shell/shell.qml"]).split()[0])
env = dict(kv.split("=", 1) for kv in open(f"/proc/{Q}/environ").read().split("\0") if "=" in kv)
for k in ("LD_PRELOAD", "QS_UNITCACHE_SRC", "QS_UNITCACHE_DIR", "QS_UNITCACHE_VERBOSE", "QT_LOGGING_RULES"): env.pop(k, None)
def child():
    os.setsid(); os.setgid(1000); os.initgroups("tablet", 1000); os.setuid(1000); os.chdir("/home/tablet")
args = ["/usr/lib/firefox/firefox"] if label.startswith("default") else ["/usr/lib/firefox/firefox", "-no-remote", "-profile", prof]
p = subprocess.Popen(args, env=env, preexec_fn=child,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
def fx():
    out = {}
    for pid in os.listdir("/proc"):
        if not pid.isdigit(): continue
        try:
            exe = os.readlink(f"/proc/{pid}/exe")
            if not exe.startswith("/usr/lib/firefox/"): continue
            s = open(f"/proc/{pid}/stat").read(); f = s[s.rfind(")") + 2:].split()
            rss = int(f[21]) * 4
            out[int(pid)] = (int(f[11]) + int(f[12]), rss)
        except OSError: pass
    return out
t0 = time.time(); hist = []
while time.time() - t0 < 75:
    time.sleep(1)
    s = fx(); hist.append((round(time.time() - t0), sum(v[0] for v in s.values()), len(s), sum(v[1] for v in s.values())))
settle = None
for i in range(2, len(hist)):
    if all(hist[j][1] - hist[j - 1][1] < 15 for j in range(i - 2, i + 1) if j > 0) and settle is None and hist[i][0] > 3:
        settle = hist[i - 2][0]; break
print(f"{label}: busy until ~{settle}s; cpu {hist[-1][1]/100:.1f}s by 75s (at 10s {hist[9][1]/100:.1f}, 20s {hist[19][1]/100:.1f}, 30s {hist[29][1]/100:.1f}); procs {hist[-1][2]}; rss {hist[-1][3]/1024:.0f} MiB")
os.killpg(p.pid, signal.SIGTERM)
for _ in range(50):
    if p.poll() is not None: break
    time.sleep(0.2)
os.system("pkill -KILL -f 'fxbench-' 2>/dev/null")
